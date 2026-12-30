# Runs a run that has already been claimed (status `running`) and records the
# outcome: an agent run's provider CLI, then commits and pushes what it changed;
# a command run's command, keeping nothing. Both in the sandbox, on the latest `dev`.
# A prepare run installs what the project needs, step by step (see Preparation).
# A promote run merges one branch into another on the remote (see Git.promote).
class AgentRunner
  # Keep at most this much of the provider's output in `agent_runs.result`.
  MAX_RESULT_BYTES = 64 * 1024

  class Failure < StandardError
    attr_reader :output

    def initialize(message, output: nil)
      super(message)
      @output = output
    end
  end

  class Cancelled < Failure; end

  # Stopped by a limit (time, steps, cost) rather than failing: what it
  # changed so far is held instead of reverted.
  class LimitReached < Failure; end

  # How Claude Code ends its output when it reaches --max-turns or --max-budget-usd.
  CLI_LIMIT = /^Error: ((?:Reached max turns|Exceeded USD budget)[^\n]*)\s*\z/

  # How much of the check command's output is kept with the agent's.
  MAX_VERIFY_BYTES = 8 * 1024
  # How much of each step's output a prepare run keeps in `steps`.
  MAX_STEP_BYTES = 4 * 1024

  # Not wrapped in the Rails executor: a run can take an hour and that
  # would block code reloading in development.
  def self.start(run)
    Thread.new do
      new(run).run
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  # Providers whose CLI can resume a conversation by id (`--resume`).
  SESSION_PROVIDERS = %w[claude_code].freeze

  # How many earlier runs of a follow-up chain are added as text when the
  # conversation can't be resumed, and how much of each one's output.
  MAX_CONTEXT_RUNS = 5
  MAX_CONTEXT_RESULT_BYTES = 8 * 1024

  # What the CLI prints when the session to resume doesn't exist (anymore).
  SESSION_NOT_FOUND = "No conversation found with session ID"

  # The configured agent instructions, the project's databases, then the run's
  # prompt and its images.
  def self.build_prompt(run, instructions = Pulse.settings.agent_instructions, held: false)
    [ instructions.presence, databases_note(run), prepared_note(run), (held_note(run.parent_run) if held), task_prompt(run), images_note(run) ].compact.join("\n\n")
  end

  # Where the run's images are written for the agent (see #write_images): in the
  # project's sandbox home, outside the clone so they're never committed.
  def self.images_dir(run)
    Sandbox.home_for(run.project).join("attachments", "run-#{run.id}")
  end

  # The paths the agent reads the run's images at, in order.
  def self.image_paths(run)
    return [] if run.image_count.zero?

    dir = Sandbox.enabled? ? "#{Sandbox::HOME}/attachments/run-#{run.id}" : images_dir(run).to_s
    run.images.select(:position, :content_type).map { |image| "#{dir}/#{image.filename}" }
  end

  def self.images_note(run)
    paths = image_paths(run)
    return if paths.empty?

    "The user attached #{paths.size == 1 ? "an image" : "#{paths.size} images"} to these instructions; " \
      "look at #{paths.size == 1 ? "it" : "them"} (read the file#{"s" if paths.size > 1}) before starting:\n" +
      paths.map { |path| "- #{path}" }.join("\n")
  end

  # The temporary databases this run has (see SandboxDatabases): only in the sandbox.
  def self.databases_note(run)
    SandboxDatabases.prompt_note(run.project.databases) if Sandbox.enabled?
  end

  # That the project was prepared (see Preparation), so the agent uses it.
  def self.prepared_note(run)
    project = run.project
    return unless project&.setup_fingerprint

    [ "The project's languages and dependencies are installed.",
      ("Pulse checks your changes with this command before pushing them: #{project.verify_command}" if project.verify_command) ]
      .compact.join(" ")
  end

  # What a run started from a chat is told first: the conversation it continues
  # was read-only.
  CHAT_NOTE = "The conversation so far was read-only. This is now a run, started by the developer to carry out what was " \
    "discussed: change the files in the project folder as needed. The latest decisions in the conversation are the ones " \
    "that count. Files may have changed since you read them, so re-read them before editing."

  # The provider session this run continues: its chat's, or its parent run's.
  # The instructions and earlier turns are already in that conversation. One
  # with a private chat in it is only resumed by its user.
  def self.resumable_session(run)
    return (run.chat.session_id if SESSION_PROVIDERS.include?(run.provider)) if run.chat

    parent = run.parent_run
    return if parent&.private_session && parent.user_id != run.user_id

    parent.session_id if parent&.session_id && parent.provider == run.provider &&
      SESSION_PROVIDERS.include?(run.provider)
  end

  # The prompt sent when resuming the chat's or the parent's conversation.
  # `held` when the parent's changes were (see #execute).
  def self.resume_prompt(run, held: false)
    if run.chat
      # The chat never had the runs' instructions.
      return [ Pulse.settings.agent_instructions.presence, CHAT_NOTE, (held_note(run.parent_run) if held),
        databases_note(run), prepared_note(run), "## New instructions\n#{run.prompt}", images_note(run) ].compact.join("\n\n")
    end

    before = if held
      "Follow-up run ##{run.id}. #{held_note(run.parent_run)}"
    else
      "Follow-up run ##{run.id}. Pulse committed and pushed your previous changes; the project folder " \
        "may have changed since (other runs or pushes), so re-read files before editing them."
    end
    [ before, databases_note(run), prepared_note(run), run.prompt, images_note(run) ].compact.join("\n\n")
  end

  # What a follow-up of a held run is told about its parent's changes. The end
  # of the output has what the check command printed, which the agent never saw.
  def self.held_note(parent)
    note = "The changes of run ##{parent.id} were not pushed: Pulse held them because " \
      "#{parent.held_reasons.join("; ")}. They are in the project folder, uncommitted, for you to continue; " \
      "other files may have changed since, so re-read them before editing."
    check = parent.result.to_s[/^#{Regexp.escape(VERIFY_HEADER)}.*\z/m]
    check ? "#{note}\n\n#{tail(check, MAX_VERIFY_BYTES)}" : note
  end

  # Starts the check command's part of a run's output.
  VERIFY_HEADER = "--- Pulse check: "

  # Prepends the earlier runs of the follow-up chain (prompt and outcome,
  # oldest first) so the provider can fix or continue that work. For a run
  # started from a chat, the chat's messages instead.
  def self.task_prompt(run)
    if run.chat
      # Without the message that started the run: it's the prompt.
      request = run.chat.messages.user.where(id: ...run.chat_message.id).last
      return [ Chat.history_text(run.chat.history(request)), CHAT_NOTE, "## New instructions\n#{run.prompt}" ].join("\n\n")
    end

    chain = []
    parent = run.parent_run
    while parent && chain.size < MAX_CONTEXT_RUNS
      chain.unshift(parent)
      parent = parent.parent_run
    end
    return run.prompt if chain.empty?

    ctx = +"This follows up on #{chain.size == 1 ? "a previous run" : "previous runs"} that may not " \
           "have been completed correctly, oldest first.\n"
    chain.each do |r|
      ctx << "\n## Run ##{r.id}\n\n### Prompt\n#{r.prompt}\n\n### Status\n#{r.status}\n"
      ctx << "\n### Commit\n#{r.commit_sha}\n" if r.commit_sha
      ctx << "\n### Error\n#{r.error}\n" if r.error
      ctx << "\n### Output\n#{tail(r.result, MAX_CONTEXT_RESULT_BYTES)}\n" if r.result
    end
    ctx << "\n## New instructions\n#{run.prompt}"
  end

  # What a promotion did, for the run's result: a line, then the commits.
  def self.promotion_summary(promotion, from)
    to, before, after = promotion.branch, promotion.before&.first(7), promotion.after.first(7)
    line = case promotion.how
    when "created" then "Created #{to} from #{from} at #{after}."
    when "up_to_date" then "#{to} already has everything on #{from} (#{after}); nothing to promote."
    when "fast_forward" then "Fast-forwarded #{to} to #{from}: #{before} → #{after}."
    else "Merged #{from} into #{to}: #{before} → #{after}."
    end
    [ line, promotion.commits.presence ].compact.join("\n\n") + "\n"
  end

  def self.commit_message(run)
    first_line = run.prompt.lines.map(&:strip).find(&:present?) || "run"
    summary = first_line.length > 60 ? "#{first_line[0, 60]}..." : first_line
    "feature: #{summary}\n\nPulse run ##{run.id}"
  end

  # The end of the output, valid UTF-8 and without NUL bytes (Postgres text can't hold them).
  def self.tail(output, max = MAX_RESULT_BYTES)
    output = output.dup.force_encoding(Encoding::UTF_8).scrub.delete("\u0000")
    return output if output.bytesize <= max

    "[output truncated]\n" + output.byteslice(-max, max).scrub("")
  end

  # The environment variable that gives `provider`'s CLI the user's token.
  def self.token_env(provider, token)
    return {} unless token

    var = if provider == "gemini" then "GEMINI_API_KEY"
    elsif token.start_with?("sk-ant-oat") then "CLAUDE_CODE_OAUTH_TOKEN"
    else "ANTHROPIC_API_KEY"
    end
    { var => token }
  end

  def initialize(run)
    @run = run
    @cancel = Concurrent::Event.new
  end

  def run
    Pulse.running[@run.id] = @cancel
    Rails.logger.info("run started: run_id=#{@run.id} project_id=#{@run.project_id}")
    output, commit_sha, held_reasons = execute
    status = held_reasons.present? ? "held" : "completed"
    Rails.logger.info("run #{status}: run_id=#{@run.id} commit=#{commit_sha.inspect}")
    @run.finish!(status, result: output, commit_sha:, held_reasons: held_reasons.to_a)
    HeldRun.continued!(@continued, @run) if @continued && commit_sha
  rescue Cancelled => e
    Rails.logger.info("run cancelled: run_id=#{@run.id}")
    discard_changes
    @run.finish!("cancelled", result: e.output)
  rescue => e
    Rails.logger.warn("run failed: run_id=#{@run.id} error=#{e.message}")
    discard_changes
    @run.finish!("failed", result: e.try(:output), error: e.message)
  ensure
    remove_images
    Pulse.running.delete(@run.id)
  end

  private
    # Writes the run's images where the agent reads them (see .image_paths).
    def write_images
      return if @run.image_count.zero?

      dir = self.class.images_dir(@run)
      FileUtils.mkdir_p(dir, mode: 0o700)
      @run.images.each { |image| File.binwrite(dir.join(image.filename), image.data) }
    rescue SystemCallError => e
      raise Failure, "write the attached images: #{e.message}"
    end

    # They stay in the database, with the run.
    def remove_images
      FileUtils.rm_rf(self.class.images_dir(@run)) if @run.image_count.positive?
    rescue SystemCallError => e
      Rails.logger.warn("could not remove run images: run_id=#{@run.id} error=#{e.message}")
    end

    # A run that fails or is cancelled leaves nothing behind: what the agent
    # changed (and a commit that couldn't be pushed) is reverted right away.
    # Nothing reached the remote, since only completed runs push. (Runs stopped by
    # a limit are held instead, see #execute.)
    def discard_changes
      return unless @synced_branch

      Git.discard(@run.project.dir, @synced_branch)
      Rails.logger.info("run changes reverted: run_id=#{@run.id}")
    rescue Git::Error => e
      Rails.logger.warn("could not revert run changes: run_id=#{@run.id} error=#{e.message}")
    end

    # [output, commit SHA (nil without one), why the changes are held (if they are)].
    def execute
      project = @run.project
      project.branch or raise Failure, "project has no branch (not cloned?)"
      # Runs always commit to `dev`, never to `main`: projects cloned on `main`
      # get a `dev` created from it.
      branch = Project::WORK_BRANCH
      # The project's credentials, whoever started the run.
      auth = project.git_auth

      begin
        if Git.set_origin(project.dir, project.repo_url)
          Rails.logger.warn("origin pointed elsewhere, reset to the project's URL: project_id=#{project.id}")
        end
        if Git.ensure_remote_branch(project.dir, branch, Project::BASE_BRANCH, auth)
          Rails.logger.info("created #{branch} from #{Project::BASE_BRANCH}: project_id=#{project.id}")
        end
      rescue Git::Error => e
        raise Failure, e.message
      end
      project.update_column(:branch, branch) if project.branch != branch
      Git.sync(project.dir, branch, auth)
      # From here on the agent or command may change the working copy.
      @synced_branch = branch
      return [ promote, nil ] if @run.promote?
      return [ prepare, nil ] if @run.prepare?
      if @run.command?
        output = run_command
        # Whatever it changed (formatters, generated files) isn't kept; ignored
        # files (dependencies, build caches) are, for the next runs.
        discard_changes
        return [ output, nil ]
      end
      base = Git.resolve(project.dir, "HEAD")
      if (failure = install(base))
        Rails.logger.warn("run goes on without up-to-date dependencies: run_id=#{@run.id} #{failure}")
      end
      restore_held_changes
      limit = nil
      output = begin
        run_agent(@run.user.settings.token)
      rescue LimitReached => e
        limit = e
        e.output
      end

      begin
        commit_sha = Git.commit_all(project.dir, self.class.commit_message(@run), committer:, author: project.commit_author)
        unless commit_sha
          raise Failure.new(limit.message, output:) if limit
          return [ output, nil ]
        end

        reasons = RunGuard.reasons(project.dir, base, commit_sha)
        if limit
          reasons.unshift(limit.message)
        elsif project.verify_command
          failure = install(commit_sha)
          output, failure = verify(output) unless failure
          reasons << failure if failure
          # Without what the check left behind.
          Git.reset(project.dir, commit_sha)
        end
        if reasons.any?
          HeldRun.keep(@run, commit_sha)
          discard_changes
          return [ output, commit_sha, reasons ]
        end
        [ output, Git.push(project.dir, branch, auth, committer:) ]
      rescue Git::Error => e
        raise Failure.new(e.message, output:)
      end
    end

    # Runs a prepare run's steps in order, recording each one's outcome, until
    # one fails. What passes is kept: the installed versions, and the tests as
    # the project's check command. Returns the output of all of them.
    def prepare
      project = @run.project
      sha = Git.resolve(project.dir, "HEAD")
      steps = @run.steps
      log = +""
      steps.each do |step|
        update_step(steps, step, "status" => "running", "started_at" => Time.current)
        log << "$ #{step["command"]}\n"
        output = run_process([ "sh", "-c", step["command"] ], name: step["name"], merge_output: true)
        log << output << "\n"
        update_step(steps, step, "status" => "completed", "finished_at" => Time.current,
          "output" => self.class.tail(output, MAX_STEP_BYTES))
        project.update!(verify_command: step["command"]) if step["name"] == "tests"
        # Before the tests, or at the end without any.
        if step["name"] != "tests" && steps[steps.index(step) + 1].then { |n| n.nil? || n["name"] == "tests" }
          project.update!(setup_fingerprint: Preparation.fingerprint(project, sha))
        end
      rescue Failure => e
        update_step(steps, step, "status" => e.is_a?(Cancelled) ? "cancelled" : "failed", "finished_at" => Time.current,
          "output" => self.class.tail(e.output.to_s, MAX_STEP_BYTES))
        raise e.class.new(e.message, output: self.class.tail(log + e.output.to_s))
      end
      discard_changes
      self.class.tail(log)
    end

    def update_step(steps, step, changes)
      step.merge!(changes)
      @run.update_columns(steps:)
    end

    # Installs the languages and dependencies of a prepared project again when
    # `sha` (checked out) needs others than those installed. Why it failed, or nil.
    def install(sha)
      project = @run.project
      return unless project.setup_fingerprint
      fingerprint = Preparation.fingerprint(project, sha)
      return if fingerprint == project.setup_fingerprint

      if (command = Preparation.install_command(project))
        run_process([ "sh", "-c", command ], name: "the installation", merge_output: true)
      end
      project.update!(setup_fingerprint: fingerprint)
      nil
    rescue Cancelled
      raise
    rescue Failure => e
      detail = e.output.to_s.strip.lines.last(5).join.strip.last(500)
      "installing its dependencies failed: #{e.message.lines.first.strip}#{": #{detail}" if detail.present?}"
    ensure
      # Without what installing changed in tracked files.
      Git.reset(project.dir, sha) if project && fingerprint
    end

    # A follow-up of a held run starts with its changes in the working copy, so
    # it can fix them; they're then part of this run's.
    def restore_held_changes
      parent = @run.parent_run
      return unless parent&.reload&.held?

      Git.apply(@run.project.dir, parent.commit_sha)
      @continued = parent
    rescue Git::Error => e
      raise Failure, "could not continue from run ##{parent.id}: #{e.message}"
    end

    # Runs the project's check command on the committed changes. The output with
    # the command's added, and why it failed (nil when it passed).
    def verify(output)
      command = @run.project.verify_command
      failure = nil
      check = begin
        run_process([ "sh", "-c", command ], name: "the check", merge_output: true)
      rescue Cancelled
        raise
      rescue Failure => e
        failure = "the project's check command failed: #{e.message.lines.first.strip}"
        e.output.to_s
      end
      added = "#{VERIFY_HEADER}#{command} (#{failure ? "failed" : "passed"}) ---"
      [ "#{output.to_s.chomp}\n\n#{added}\n#{self.class.tail(check, MAX_VERIFY_BYTES)}", failure ]
    end

    # Commits are authored by the owner of the git token, committed by Pulse ([git]).
    def committer
      config = Pulse.settings
      Git::Identity.new(name: config.git_author_name, email: config.git_author_email)
    end

    # Brings the run's target branch up to its source branch on the remote
    # (see Git.promote) and returns what it did, in words. The clone is back on
    # `dev` afterwards, whatever happened.
    def promote
      project = @run.project
      from, to = @run.source_branch, @run.target_branch
      promotion = Git.promote(project.dir, from, to, project.git_auth, message: "Promote #{from} to #{to}\n\nPulse run ##{@run.id}",
        committer:, author: project.commit_author)
      Rails.logger.info("promoted: run_id=#{@run.id} #{from} -> #{to} (#{promotion.how}) #{promotion.after}")
      self.class.promotion_summary(promotion, from)
    rescue Git::Error => e
      raise Failure, e.message
    ensure
      begin
        Git.checkout(project.dir, Project::WORK_BRANCH)
      rescue Git::Error => e
        Rails.logger.warn("could not check dev out again: run_id=#{@run.id} error=#{e.message}")
      end
    end

    # Resumes the chat's or parent run's conversation when possible, and falls back to
    # a fresh one with the earlier messages or runs as text when that session is gone.
    def run_agent(token)
      write_images
      if SESSION_PROVIDERS.include?(@run.provider)
        # Set before starting, so a cancelled or timed-out run can be resumed too.
        @run.update_column(:session_id, SecureRandom.uuid)
      end

      if (resume = self.class.resumable_session(@run))
        begin
          return run_provider(self.class.resume_prompt(@run, held: !!@continued), token, resume:)
        rescue Cancelled
          raise
        rescue Failure => e
          raise unless "#{e.message}\n#{e.output}".include?(SESSION_NOT_FOUND)

          Rails.logger.info("run session gone, starting a new one: run_id=#{@run.id} session=#{resume}")
        end
      end
      run_provider(self.class.build_prompt(@run, held: !!@continued), token)
    end

    def run_provider(prompt, token, resume: nil)
      provider = Pulse.settings.providers.fetch(@run.provider) { raise Failure, "unknown provider" }
      argv = [ provider.command, *provider.args, *limit_args(provider) ]
      argv += [ "--model", @run.model ] if @run.model
      # --session-id with --resume needs --fork-session: the parent's session stays
      # as it was, so a run can be followed up more than once.
      argv += [ "--resume", resume, "--fork-session" ] if resume
      argv += [ "--session-id", @run.session_id ] if @run.session_id
      argv += [ "-p", prompt ]

      # Only the token reaches the CLI, not Pulse's environment.
      output = begin
        run_process(argv, name: provider.command, env: token_env(token))
      rescue Cancelled, LimitReached
        raise
      rescue Failure => e
        limit = e.output.to_s[CLI_LIMIT, 1] or raise
        raise LimitReached.new("the agent was stopped: #{limit}", output: e.output)
      end
      limit = output[CLI_LIMIT, 1] or return output
      raise LimitReached.new("the agent was stopped: #{limit}", output:)
    end

    # Claude Code's own limits, unless the config's args already set them.
    def limit_args(provider)
      return [] unless @run.provider == "claude_code"

      limits = Pulse.settings.runs
      { "--max-turns" => limits.max_turns, "--max-budget-usd" => limits.max_budget_usd }.flat_map do |flag, value|
        value.positive? && provider.args.none? { |a| a == flag || a.start_with?("#{flag}=") } ? [ flag, value.to_s ] : []
      end
    end

    # The project's command through `sh -c`, without any token. Its output and
    # errors together, as in a terminal.
    def run_command
      run_process([ "sh", "-c", @run.prompt ], name: @run.command_name, merge_output: true)
    end

    # Runs `argv` in the project's sandbox and returns its output; raises
    # Failure (Cancelled) when it fails, times out or is cancelled.
    def run_process(argv, name:, env: {}, merge_output: false)
      out_r, out_w = IO.pipe
      err_r, err_w = IO.pipe unless merge_output
      env, argv, chdir = Sandbox.command(@run.project, argv, env:)
      # Own process group, so cancelling also stops anything it spawned (and
      # bwrap takes down the whole sandbox with it).
      pid = begin
        Process.spawn(env, *argv, chdir:, pgroup: true, in: File::NULL, out: out_w, err: err_w || out_w)
      rescue SystemCallError => e
        raise Failure, "start #{name}: #{e.message}"
      ensure
        out_w.close
        err_w&.close
      end
      @run.update_column(:process_id, pid)

      stdout = Thread.new { out_r.read }
      stderr = Thread.new { err_r.read } if err_r
      waiter = Process.detach(pid)
      ending = wait(waiter)
      unless ending == :exited
        begin
          Process.kill(:KILL, -pid)
        rescue Errno::ESRCH
        end
        waiter.join
      end
      output = self.class.tail(stdout.value)
      errors = stderr ? self.class.tail(stderr.value).strip : ""
      out_r.close
      err_r&.close

      case ending
      when :cancelled then raise Cancelled.new("cancelled", output:)
      when :timed_out
        raise LimitReached.new("timed out after #{Pulse.settings.run_timeout_minutes} minutes", output:)
      end
      status = waiter.value
      return output if status.success?

      exit = status.exitstatus ? "exit status: #{status.exitstatus}" : "signal: #{status.termsig}"
      # CLIs often say what went wrong on stdout (e.g. a bad token): without
      # anything on stderr, the end of the output explains the failure.
      errors = output.strip.lines.last(5).join.strip.last(500) if errors.blank? && !merge_output
      raise Failure.new("#{name} exited with #{exit}#{": #{errors}" if errors.present?}", output:)
    end

    # Waits for the provider to exit, to be cancelled or to time out.
    def wait(waiter)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Pulse.settings.run_timeout_minutes * 60
      loop do
        return :exited if waiter.join(0.5)
        return :cancelled if @cancel.set?
        return :timed_out if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      end
    end

    def token_env(token) = self.class.token_env(@run.provider, token)
end
