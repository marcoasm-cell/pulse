# Runs a run that has already been claimed (status `running`) and records the
# outcome: an agent run's provider CLI, then commits and pushes what it changed;
# a command run's command, keeping nothing. Both in the sandbox, on the latest `dev`.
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
  def self.build_prompt(run, instructions = Pulse.settings.agent_instructions)
    [ instructions.presence, databases_note(run), task_prompt(run), images_note(run) ].compact.join("\n\n")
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

  # The parent run's provider session when this run can continue it: the
  # instructions and earlier turns are already in that conversation.
  def self.resumable_session(run)
    parent = run.parent_run
    parent.session_id if parent&.session_id && parent.provider == run.provider &&
      SESSION_PROVIDERS.include?(run.provider)
  end

  # The prompt sent when resuming the parent's conversation.
  def self.resume_prompt(run)
    [ "Follow-up run ##{run.id}. Pulse committed and pushed your previous changes; the project folder " \
      "may have changed since (other runs or pushes), so re-read files before editing them.",
      databases_note(run), run.prompt, images_note(run) ].compact.join("\n\n")
  end

  # Prepends the earlier runs of the follow-up chain (prompt and outcome,
  # oldest first) so the provider can fix or continue that work.
  def self.task_prompt(run)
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
    output, commit_sha = execute
    Rails.logger.info("run completed: run_id=#{@run.id} commit=#{commit_sha.inspect}")
    @run.finish!("completed", result: output, commit_sha:)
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
    # Nothing reached the remote, since only completed runs push.
    def discard_changes
      return unless @synced_branch

      Git.discard(@run.project.dir, @synced_branch)
      Rails.logger.info("run changes reverted: run_id=#{@run.id}")
    rescue Git::Error => e
      Rails.logger.warn("could not revert run changes: run_id=#{@run.id} error=#{e.message}")
    end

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
      if @run.command?
        output = run_command
        # Whatever it changed (formatters, generated files) isn't kept; ignored
        # files (dependencies, build caches) are, for the next runs.
        discard_changes
        return [ output, nil ]
      end
      output = run_agent(@run.user.settings.token)

      commit_sha = begin
        if Git.commit_all(project.dir, self.class.commit_message(@run), committer:, author: project.commit_author)
          Git.push(project.dir, branch, auth, committer:)
        end
      rescue Git::Error => e
        raise Failure.new(e.message, output:)
      end
      [ output, commit_sha ]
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

    # Resumes the parent run's conversation when possible, and falls back to
    # a fresh one with the earlier runs as text when that session is gone.
    def run_agent(token)
      write_images
      if SESSION_PROVIDERS.include?(@run.provider)
        # Set before starting, so a cancelled or timed-out run can be resumed too.
        @run.update_column(:session_id, SecureRandom.uuid)
      end

      if (resume = self.class.resumable_session(@run))
        begin
          return run_provider(self.class.resume_prompt(@run), token, resume:)
        rescue Cancelled
          raise
        rescue Failure => e
          raise unless "#{e.message}\n#{e.output}".include?(SESSION_NOT_FOUND)

          Rails.logger.info("run session gone, starting a new one: run_id=#{@run.id} session=#{resume}")
        end
      end
      run_provider(self.class.build_prompt(@run), token)
    end

    def run_provider(prompt, token, resume: nil)
      provider = Pulse.settings.providers.fetch(@run.provider) { raise Failure, "unknown provider" }
      argv = [ provider.command, *provider.args ]
      argv += [ "--model", @run.model ] if @run.model
      # --session-id with --resume needs --fork-session: the parent's session stays
      # as it was, so a run can be followed up more than once.
      argv += [ "--resume", resume, "--fork-session" ] if resume
      argv += [ "--session-id", @run.session_id ] if @run.session_id
      argv += [ "-p", prompt ]

      # Only the token reaches the CLI, not Pulse's environment.
      run_process(argv, name: provider.command, env: token_env(token))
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
        raise Failure.new("timed out after #{Pulse.settings.run_timeout_minutes} minutes", output:)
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
