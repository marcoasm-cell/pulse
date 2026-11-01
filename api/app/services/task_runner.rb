# Runs a task that has already been claimed (status `running`) and records the outcome.
class TaskRunner
  # Keep at most this much of the provider's output in `tasks.result`.
  MAX_RESULT_BYTES = 64 * 1024

  class Failure < StandardError
    attr_reader :output

    def initialize(message, output: nil)
      super(message)
      @output = output
    end
  end

  class Cancelled < Failure; end

  # Not wrapped in the Rails executor: a task can run for an hour and that
  # would block code reloading in development.
  def self.start(task)
    Thread.new do
      new(task).run
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  # Prepends the referenced task's prompt and outcome so the provider can fix
  # or continue that work.
  def self.build_prompt(task)
    parent = task.parent_task
    return task.prompt unless parent

    ctx = +"This task follows up on a previous task (##{parent.id}) that may not have been completed correctly.\n\n" \
          "## Previous task prompt\n#{parent.prompt}\n\n## Previous task status\n#{parent.status}\n"
    ctx << "\n## Previous task commit\n#{parent.commit_sha}\n" if parent.commit_sha
    ctx << "\n## Previous task error\n#{parent.error}\n" if parent.error
    ctx << "\n## Previous task output\n#{parent.result}\n" if parent.result
    ctx << "\n## New instructions\n#{task.prompt}"
  end

  def self.commit_message(task)
    first_line = task.prompt.lines.map(&:strip).find(&:present?) || "task"
    summary = first_line.length > 60 ? "#{first_line[0, 60]}..." : first_line
    "feature: #{summary}\n\nPulse task ##{task.id}"
  end

  # The end of the output, valid UTF-8 and without NUL bytes (Postgres text can't hold them).
  def self.tail(output)
    output = output.dup.force_encoding(Encoding::UTF_8).scrub.delete("\u0000")
    return output if output.bytesize <= MAX_RESULT_BYTES

    "[output truncated]\n" + output.byteslice(-MAX_RESULT_BYTES, MAX_RESULT_BYTES).scrub("")
  end

  def initialize(task)
    @task = task
    @cancel = Concurrent::Event.new
  end

  def run
    Pulse.running[@task.id] = @cancel
    Rails.logger.info("task started: task_id=#{@task.id} project_id=#{@task.project_id}")
    output, commit_sha = execute
    Rails.logger.info("task completed: task_id=#{@task.id} commit=#{commit_sha.inspect}")
    @task.finish!("completed", result: output, commit_sha:)
  rescue Cancelled => e
    Rails.logger.info("task cancelled: task_id=#{@task.id}")
    @task.finish!("cancelled", result: e.output)
  rescue => e
    Rails.logger.warn("task failed: task_id=#{@task.id} error=#{e.message}")
    @task.finish!("failed", result: e.try(:output), error: e.message)
  ensure
    Pulse.running.delete(@task.id)
  end

  private
    def execute
      project = @task.project
      branch = project.branch or raise Failure, "project has no branch (not cloned?)"
      settings = @task.user.settings
      auth = settings.git_auth

      Git.sync(project.dir, branch, auth)
      output = run_provider(project.dir, self.class.build_prompt(@task), settings.token)

      config = Pulse.settings
      commit_sha = begin
        if Git.commit_all(project.dir, self.class.commit_message(@task),
            author_name: config.git_author_name, author_email: config.git_author_email)
          Git.push(project.dir, branch, auth)
        end
      rescue Git::Error => e
        raise Failure.new(e.message, output:)
      end
      [ output, commit_sha ]
    end

    def run_provider(dir, prompt, token)
      provider = Pulse.settings.providers.fetch(@task.provider) { raise Failure, "unknown provider" }
      argv = [ provider.command, *provider.args ]
      argv += [ "--model", @task.model ] if @task.model
      argv += [ "-p", prompt ]

      out_r, out_w = IO.pipe
      err_r, err_w = IO.pipe
      # Own process group, so cancelling also stops anything the CLI spawned.
      pid = begin
        Process.spawn(token_env(token), *argv, chdir: dir.to_s, pgroup: true,
          in: File::NULL, out: out_w, err: err_w)
      rescue SystemCallError => e
        raise Failure, "start #{provider.command}: #{e.message}"
      ensure
        out_w.close
        err_w.close
      end
      @task.update_column(:process_id, pid)

      stdout = Thread.new { out_r.read }
      stderr = Thread.new { err_r.read }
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
      errors = self.class.tail(stderr.value)
      out_r.close
      err_r.close

      case ending
      when :cancelled then raise Cancelled.new("cancelled", output:)
      when :timed_out
        raise Failure.new("timed out after #{Pulse.settings.task_timeout_minutes} minutes", output:)
      end
      status = waiter.value
      return output if status.success?

      exit = status.exitstatus ? "exit status: #{status.exitstatus}" : "signal: #{status.termsig}"
      raise Failure.new("#{provider.command} exited with #{exit}: #{errors.strip}", output:)
    end

    # Waits for the provider to exit, to be cancelled or to time out.
    def wait(waiter)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Pulse.settings.task_timeout_minutes * 60
      loop do
        return :exited if waiter.join(0.5)
        return :cancelled if @cancel.set?
        return :timed_out if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      end
    end

    def token_env(token)
      return {} unless token

      var = if @task.provider == "gemini" then "GEMINI_API_KEY"
      elsif token.start_with?("sk-ant-oat") then "CLAUDE_CODE_OAUTH_TOKEN"
      else "ANTHROPIC_API_KEY"
      end
      { var => token }
    end
end
