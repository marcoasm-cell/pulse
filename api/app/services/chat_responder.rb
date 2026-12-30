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
    Do not create, change or delete files, and do not commit, push or switch branches: the folder is read-only. When changes are needed, describe them; when the developer agrees, they can press Run in this chat to have you make them.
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

  # Claude Code only prints its reply once it's done, unless asked for its
  # events as JSON lines (see .reply_text), so the reply can be shown as it's
  # written. Other CLIs print the text as it comes.
  CLAUDE_STREAM_ARGS = %w[--output-format stream-json --verbose --include-partial-messages].freeze

  # How often the reply being written is saved, at most (seconds).
  STREAM_INTERVAL = 1.0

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
      parts << Chat.history_text(history)
      parts.concat(run_notes(chat, message))
      parts << "## New message\n#{message.content}"
    else
      parts << message.content
    end
    parts << images_note(chat, message)
    parts.compact.join("\n\n")
  end

  # The message sent when resuming the conversation.
  def self.resume_prompt(chat, message)
    [ *run_notes(chat, message), message.content, images_note(chat, message) ].compact.join("\n\n")
  end

  # Where a message's images are written for the agent (see #write_images): in
  # the sandbox home of the chat's workspace, which it can write to even though
  # the project is read-only, and outside the clone.
  def self.images_dir(chat, message)
    Sandbox.home_for(chat.workspace).join("attachments", "chat-message-#{message.id}")
  end

  # The paths the agent reads the message's images at, in order.
  def self.image_paths(chat, message)
    return [] if message.image_count.to_i.zero?

    dir = Sandbox.enabled? ? "#{Sandbox::HOME}/attachments/chat-message-#{message.id}" : images_dir(chat, message).to_s
    message.images.select(:position, :content_type).map { |image| "#{dir}/#{image.filename}" }
  end

  def self.images_note(chat, message)
    paths = image_paths(chat, message)
    return if paths.empty?

    "The developer attached #{paths.size == 1 ? "an image" : "#{paths.size} images"} to this message; " \
      "look at #{paths.size == 1 ? "it" : "them"} (read the file#{"s" if paths.size > 1}) before answering:\n" +
      paths.map { |path| "- #{path}" }.join("\n")
  end

  # The reply in the provider's output so far. With Claude Code's stream-json
  # (see CLAUDE_STREAM_ARGS): the final answer once it's there, otherwise the
  # text of its messages, the one being written included. Any other output
  # (another CLI, or its config asking for text) is the reply as it is.
  def self.reply_text(output)
    return output unless output.include?('{"type"')

    texts = []
    writing = +""
    result = nil
    events = 0
    output.each_line do |line|
      event = begin
        JSON.parse(line)
      rescue JSON::ParserError
        next # The last line, still being written.
      end
      next unless event.is_a?(Hash)

      events += 1
      case event["type"]
      when "stream_event"
        stream = event["event"].is_a?(Hash) ? event["event"] : {}
        delta = stream["delta"].is_a?(Hash) ? stream["delta"] : {}
        if stream["type"] == "message_start"
          writing = +""
        elsif stream["type"] == "content_block_delta" && delta["type"] == "text_delta"
          writing << delta["text"].to_s
        end
      when "assistant"
        content = event["message"]["content"] if event["message"].is_a?(Hash)
        text = (content.is_a?(Array) ? content : []).filter_map { |c| c["text"] if c.is_a?(Hash) && c["type"] == "text" }.join
        texts << text if text.present?
        writing = +""
      when "result"
        result = event["result"].to_s if event.key?("result")
      end
    end
    return output if events.zero?
    return result if result

    [ *texts, writing.presence ].compact.join("\n\n")
  end

  # What the agent has to know about the runs started from the chat since its
  # last reply: how they ended, and that it's a conversation again.
  def self.run_notes(chat, message)
    earlier = chat.messages.where(id: ...message.id)
    replied = earlier.assistant.completed.where(agent_run_id: nil).last&.id || 0
    runs = earlier.where(id: (replied + 1)..).where.not(agent_run_id: nil).includes(:agent_run).map(&:agent_run)
    return [] if runs.empty?

    [ "#{runs.map { |run| run_note(run) }.join("\n")}\nThis is the conversation again, not a run: the folder is read-only, " \
      "so don't change files. They may have changed since you read them." ]
  end

  def self.run_note(run)
    outcome = case run.status
    when "held"
      "Pulse held its changes, which aren't on `dev` or in the folder until the developer approves them, because #{run.held_reasons.join("; ")}."
    when "failed" then "it failed and its changes were reverted: #{run.error}"
    when "cancelled" then "it was cancelled and its changes were reverted."
    when "rejected"
      run.commit_sha ? "its changes were pushed to `dev` (#{run.commit_sha.first(7)}), but the developer rejected them." : "the developer rejected it; it left no changes on `dev`."
    else
      run.commit_sha ? "its changes were pushed to `dev` (#{run.commit_sha.first(7)})." : "it finished; it has no changes of its own on `dev`."
    end
    "Run ##{run.id}, started from this conversation, is over: #{outcome}"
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

    write_images(message)
    output = reply_to(message)
    @reply.finish!("completed", content: output.strip)
  rescue AgentRunner::Cancelled => e
    @reply.finish!("cancelled", content: e.output.to_s.strip)
  rescue => e
    Rails.logger.warn("chat reply failed: chat_id=#{@chat.id} message_id=#{@reply.id} error=#{e.message}")
    @reply.finish!("failed", content: e.try(:output).to_s.strip, error: e.message)
  ensure
    remove_images(message) if message
    Pulse.running.delete(self.class.running_key(@reply))
  end

  private
    # Writes the message's images where the agent reads them (see .image_paths).
    def write_images(message)
      return if message.image_count.zero?

      dir = self.class.images_dir(@chat, message)
      FileUtils.mkdir_p(dir, mode: 0o700)
      message.images.each { |image| File.binwrite(dir.join(image.filename), image.data) }
    rescue SystemCallError => e
      raise AgentRunner::Failure, "write the attached images: #{e.message}"
    end

    def remove_images(message)
      FileUtils.rm_rf(self.class.images_dir(@chat, message)) if message.image_count.positive?
    rescue SystemCallError => e
      Rails.logger.warn("could not remove chat images: message_id=#{message.id} error=#{e.message}")
    end

    # Saves the reply written so far, for the chat to show it while it's
    # written; not more often than STREAM_INTERVAL, nor once it's finished.
    def stream(output)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return if @streamed_at && now - @streamed_at < STREAM_INTERVAL

      text = reply_in(output.dup.force_encoding(Encoding::UTF_8).scrub("").delete("\u0000")).strip
      return if text.empty? || text == @streamed

      @streamed_at = now
      @streamed = text
      ChatMessage.pending.where(id: @reply.id).update_all(content: AgentRunner.tail(text))
    rescue StandardError => e
      # Only a preview: never a reason to stop the reply.
      Rails.logger.warn("could not save the reply so far: message_id=#{@reply.id} error=#{e.message}")
    end

    # The reply in the provider's output: read from the events when they were
    # asked for (see CLAUDE_STREAM_ARGS), otherwise the output as it is.
    def reply_in(output)
      @stream_json ? self.class.reply_text(output) : output
    end

    def reply_to(message)
      claude = AgentRunner::SESSION_PROVIDERS.include?(@chat.provider)

      if claude && @chat.session_id
        begin
          session = SecureRandom.uuid
          output = run_provider(self.class.resume_prompt(@chat, message), session:, resume: @chat.session_id)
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
      output = run_provider(self.class.build_prompt(@chat, message, @chat.history(message)), session:)
      @chat.update_column(:session_id, session) if session
      output
    end

    def run_provider(prompt, session: nil, resume: nil)
      provider = Pulse.settings.providers.fetch(@chat.provider) { raise AgentRunner::Failure, "unknown provider" }
      argv = [ provider.command, *provider.args ]
      if @chat.provider == "claude_code"
        argv += CLAUDE_READ_ONLY_ARGS
        # Not when the config's args already pick an output format.
        @stream_json = provider.args.none? { |a| a == "--output-format" || a.start_with?("--output-format=") }
        argv += CLAUDE_STREAM_ARGS if @stream_json
      end
      argv += [ "--model", @chat.model ] if @chat.model
      argv += [ "--resume", resume, "--fork-session" ] if resume
      argv += [ "--session-id", session ] if session
      argv += [ "-p", prompt ]

      env = AgentRunner.token_env(@chat.provider, @chat.user.settings.token)
      run_process(argv, name: provider.command, env:)
    end

    # Runs `argv` in the chat's sandbox (see Chat#workspace), read-only, and
    # returns the reply in its output (see .reply_text), saving it as it's
    # written (see #stream); raises AgentRunner::Failure (Cancelled) when it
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

      # Read as it comes, so the reply can be saved while it's written.
      received = String.new(encoding: Encoding::BINARY)
      lock = Mutex.new
      stdout = Thread.new do
        loop do
          chunk = out_r.readpartial(64 * 1024)
          lock.synchronize { received << chunk }
        end
      rescue EOFError, IOError
        lock.synchronize { received.dup }
      end
      stderr = Thread.new { err_r.read }
      waiter = Process.detach(pid)
      ending = wait(waiter) { stream(lock.synchronize { received.dup }) }
      unless ending == :exited
        begin
          Process.kill(:KILL, -pid)
        rescue Errno::ESRCH
        end
        waiter.join
      end
      raw = stdout.value.force_encoding(Encoding::UTF_8).scrub
      output = AgentRunner.tail(reply_in(raw))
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
      errors = (output.presence || raw).strip.lines.last(5).join.strip.last(500) if errors.blank?
      raise AgentRunner::Failure.new("#{name} exited with #{exit}#{": #{errors}" if errors.present?}", output:)
    end

    # Waits for the process, calling the block in between.
    def wait(waiter)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Pulse.settings.run_timeout_minutes * 60
      loop do
        return :exited if waiter.join(0.5)
        return :cancelled if @cancel.set?
        return :timed_out if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        yield if block_given?
      end
    end
end
