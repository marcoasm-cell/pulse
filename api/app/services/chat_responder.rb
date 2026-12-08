# Writes the agent's reply to a chat message: runs the user's provider CLI in
# the project's sandbox, with the clone mounted read-only, on whatever the clone
# has checked out (`dev`), or for a general chat in the user's empty, read-only
# chat workspace (see Chat#workspace). Unlike a run it doesn't wait for the
# project's run slot, sync or commit anything.
#
# With Claude Code, each reply resumes the chat's conversation (forking it, so a
# failed reply leaves the previous one to resume); otherwise, or when that
# session is gone, the earlier messages are sent as text.
class ChatResponder
  # Put before the first message instead of the runs' agent instructions.
  INSTRUCTIONS = <<~TEXT.strip.freeze
    You are chatting with a developer using Pulse about the project in the current folder: a clone of its git repository, on its `dev` branch.
    This is a conversation, not a run: answer questions, explain the code, discuss ideas and help plan work. Read the files you need to give accurate answers.
    Do not create, change or delete files, and do not commit, push or switch branches: the folder is read-only. When changes are needed, describe them; the developer can start a run in Pulse to make them.
    Reply in the language the developer writes in, using Markdown.
  TEXT

  # The same, for a general chat (about no project).
  GENERAL_INSTRUCTIONS = <<~TEXT.strip.freeze
    You are chatting with a developer using Pulse. This is a general conversation, not about any of their projects and not a run: answer questions, explain concepts, discuss ideas and help plan work.
    The current folder is empty and read-only: do not create, change or delete files. When code is needed, write it in your reply.
    Reply in the language the developer writes in, using Markdown.
  TEXT

  # Claude Code tools a chat can't use: it only reads the project.
  CLAUDE_READ_ONLY_ARGS = %w[--disallowedTools=Edit,Write,NotebookEdit].freeze

  # How many earlier messages are sent as text when the conversation can't be
  # resumed, and how much of each one.
  MAX_CONTEXT_MESSAGES = 20
  MAX_CONTEXT_MESSAGE_BYTES = 8 * 1024

  # Not wrapped in the Rails executor: a reply can take long (see AgentRunner.start).
  def self.start(reply)
    responder = new(reply)
    Thread.new do
      responder.run
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  # Its cancellation event in Pulse.running, next to the runs' (so stopping the
  # server stops replies too).
  def self.running_key(reply) = "chat-message-#{reply.id}"

  # Stops a pending reply being written in this process; false if it isn't.
  def self.cancel(reply)
    event = Pulse.running[running_key(reply)] or return false
    event.set
    true
  end

  # The first prompt of a conversation: the instructions, the project (if
  # any), the earlier messages when there are any (a conversation that can't
  # be resumed), then the new message.
  def self.build_prompt(chat, message, history = [])
    project = chat.project
    parts = project ? [ INSTRUCTIONS, "Project: #{project.name} (#{project.repo_url})" ] : [ GENERAL_INSTRUCTIONS ]
    if history.any?
      ctx = +"The conversation so far, oldest first:\n"
      history.each do |m|
        ctx << "\n## #{m.user? ? "Developer" : "You"}\n#{AgentRunner.tail(m.content, MAX_CONTEXT_MESSAGE_BYTES)}\n"
      end
      parts << ctx
      parts << "## New message\n#{message.content}"
    else
      parts << message.content
    end
    parts.join("\n\n")
  end

  def initialize(reply)
    @reply = reply
    @chat = reply.chat
    @cancel = Concurrent::Event.new
    # Registered right away, so the reply can be stopped before it starts.
    Pulse.running[self.class.running_key(reply)] = @cancel
  end

  def run
    message = @chat.messages.user.where(id: ...@reply.id).last or raise AgentRunner::Failure, "no message to reply to"
    if @chat.project && !@chat.project.ready?
      raise AgentRunner::Failure, "project is #{@chat.project.status}; its repository isn't cloned"
    end

    output = reply_to(message)
    @reply.finish!("completed", content: output.strip)
  rescue AgentRunner::Cancelled => e
    @reply.finish!("cancelled", content: e.output.to_s.strip)
  rescue => e
    Rails.logger.warn("chat reply failed: chat_id=#{@chat.id} message_id=#{@reply.id} error=#{e.message}")
    @reply.finish!("failed", content: e.try(:output).to_s.strip, error: e.message)
  ensure
    Pulse.running.delete(self.class.running_key(@reply))
  end

  private
    def reply_to(message)
      claude = AgentRunner::SESSION_PROVIDERS.include?(@chat.provider)

      if claude && @chat.session_id
        begin
          session = SecureRandom.uuid
          output = run_provider(message.content, session:, resume: @chat.session_id)
          @chat.update_column(:session_id, session)
          return output
        rescue AgentRunner::Cancelled
          raise
        rescue AgentRunner::Failure => e
          raise unless "#{e.message}\n#{e.output}".include?(AgentRunner::SESSION_NOT_FOUND)

          Rails.logger.info("chat session gone, starting a new one: chat_id=#{@chat.id} session=#{@chat.session_id}")
        end
      end

      session = SecureRandom.uuid if claude
      output = run_provider(self.class.build_prompt(@chat, message, history(message)), session:)
      @chat.update_column(:session_id, session) if session
      output
    end

    # The finished messages before `message`, oldest first.
    def history(message)
      @chat.messages.where(id: ...message.id).where(status: "completed")
        .where.not(content: "").reorder(id: :desc).limit(MAX_CONTEXT_MESSAGES).to_a.reverse
    end

    def run_provider(prompt, session: nil, resume: nil)
      provider = Pulse.settings.providers.fetch(@chat.provider) { raise AgentRunner::Failure, "unknown provider" }
      argv = [ provider.command, *provider.args ]
      argv += CLAUDE_READ_ONLY_ARGS if @chat.provider == "claude_code"
      argv += [ "--model", @chat.model ] if @chat.model
      argv += [ "--resume", resume, "--fork-session" ] if resume
      argv += [ "--session-id", session ] if session
      argv += [ "-p", prompt ]

      env = AgentRunner.token_env(@chat.provider, @chat.user.settings.token)
      run_process(argv, name: provider.command, env:)
    end

    # Runs `argv` in the chat's sandbox (see Chat#workspace), read-only, and
    # returns its output; raises AgentRunner::Failure (Cancelled) when it
    # fails, times out or is cancelled.
    def run_process(argv, name:, env:)
      out_r, out_w = IO.pipe
      err_r, err_w = IO.pipe
      env, argv, chdir = Sandbox.command(@chat.workspace, argv, env:, read_only: true)
      pid = begin
        Process.spawn(env, *argv, chdir:, pgroup: true, in: File::NULL, out: out_w, err: err_w)
      rescue SystemCallError => e
        raise AgentRunner::Failure, "start #{name}: #{e.message}"
      ensure
        out_w.close
        err_w.close
      end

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
      output = AgentRunner.tail(stdout.value)
      errors = AgentRunner.tail(stderr.value).strip
      out_r.close
      err_r.close

      case ending
      when :cancelled then raise AgentRunner::Cancelled.new("cancelled", output:)
      when :timed_out
        raise AgentRunner::Failure.new("timed out after #{Pulse.settings.run_timeout_minutes} minutes", output:)
      end
      status = waiter.value
      return output if status.success?

      exit = status.exitstatus ? "exit status: #{status.exitstatus}" : "signal: #{status.termsig}"
      errors = output.strip.lines.last(5).join.strip.last(500) if errors.blank?
      raise AgentRunner::Failure.new("#{name} exited with #{exit}#{": #{errors}" if errors.present?}", output:)
    end

    def wait(waiter)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Pulse.settings.run_timeout_minutes * 60
      loop do
        return :exited if waiter.join(0.5)
        return :cancelled if @cancel.set?
        return :timed_out if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      end
    end
end
