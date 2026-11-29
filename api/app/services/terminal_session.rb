require "pty"
require "io/console"

# A web terminal on a project: a shell in the project's sandbox, on the latest
# `dev`, with no tokens. It's recorded as a run of kind `terminal` that holds
# the project's run slot while open, and like a command run it keeps nothing:
# what was changed is thrown away when it closes (ignored files are kept).
#
#   run, ticket = TerminalSession.open(project, user)   # POST, authenticated
#   TerminalSession.take(ticket)                        # the WebSocket, once
#
# Ends when the shell exits, the browser disconnects, the run is cancelled, or
# after IDLE_TIMEOUT without input or the runs' timeout.
class TerminalSession
  class Busy < StandardError; end

  # How long the browser has to connect with its ticket.
  TICKET_TTL = 30
  IDLE_TIMEOUT = 15 * 60
  SHELLS = %w[/bin/bash /bin/sh].freeze

  def self.tickets
    @tickets ||= Concurrent::Map.new
  end

  # Takes the project's run slot (Busy when a run or terminal has it), brings
  # the clone to the latest dev and returns [run, ticket].
  def self.open(project, user)
    run = begin
      AgentRun.create!(user:, project:, kind: "terminal", prompt: "terminal", status: "running", started_at: Time.current)
    rescue ActiveRecord::RecordNotUnique
      raise Busy, "project has a run in progress; wait for it or cancel it first"
    end
    begin
      Git.sync(project.dir, Project::WORK_BRANCH, project.git_auth)
    rescue Git::Error => e
      run.finish!("failed", error: e.message)
      raise
    end

    ticket = SecureRandom.urlsafe_base64(32)
    tickets[ticket] = run.id
    Concurrent::ScheduledTask.execute(TICKET_TTL) { expire(ticket) }
    [ run, ticket ]
  end

  # The run a ticket opens, once; nil for unknown or used tickets.
  def self.take(ticket)
    id = tickets.delete(ticket.to_s) or return
    AgentRun.find_by(id:, status: "running")
  end

  # A ticket nobody used: the terminal never connected.
  def self.expire(ticket)
    id = tickets.delete(ticket) or return
    Rails.application.executor.wrap do
      run = AgentRun.find_by(id:, status: "running") or next
      discard(run)
      run.finish!("cancelled", error: "the terminal never connected")
    end
  end

  def self.discard(run)
    Git.discard(run.project.dir, Project::WORK_BRANCH)
  rescue Git::Error => e
    Rails.logger.warn("could not revert terminal changes: run_id=#{run.id} error=#{e.message}")
  end

  # `output` gets the shell's bytes; `closed` gets the run once it's finished.
  def initialize(run, output:, closed:)
    @run = run
    @output = output
    @closed = closed
    @cancel = Concurrent::Event.new
    @lock = Mutex.new
    @last_input = monotonic
  end

  def start(cols: 80, rows: 24)
    return if @finished

    Pulse.running[@run.id] = @cancel
    shell = SHELLS.find { |s| File.executable?(s) }
    env, argv, chdir = Sandbox.command(@run.project, [ shell, "-l" ],
      env: { "TERM" => "xterm-256color", "PS1" => "\\w \\$ " }, interactive: true)
    @pty, @input, @pid = PTY.spawn(env, *argv, chdir:)
    @pty.winsize = [ rows, cols ]
    @run.update_column(:process_id, @pid)
    Rails.logger.info("terminal opened: run_id=#{@run.id} project_id=#{@run.project_id} user_id=#{@run.user_id}")

    Thread.new { pump }
    Thread.new { watch }
  rescue SystemCallError, IOError => e
    finish("failed", "could not start the terminal: #{e.message}")
  end

  def input(data)
    @last_input = monotonic
    @input&.write(data)
  rescue IOError, SystemCallError
    nil
  end

  def resize(cols, rows)
    @pty&.winsize = [ rows.to_i.clamp(2, 500), cols.to_i.clamp(2, 1000) ]
  rescue IOError, SystemCallError
    nil
  end

  # The browser went away.
  def disconnected
    finish("completed", nil)
  end

  private
    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # The shell's output to the browser until it exits.
    def pump
      loop { @output.call(@pty.readpartial(16 * 1024)) }
    rescue EOFError, Errno::EIO, IOError
      finish("completed", nil)
    end

    def watch
      deadline = monotonic + Pulse.settings.run_timeout_minutes * 60
      until @finished
        if @cancel.wait(1)
          finish("cancelled", nil)
        elsif monotonic - @last_input > IDLE_TIMEOUT
          finish("failed", "closed after #{IDLE_TIMEOUT / 60} minutes without input")
        elsif monotonic > deadline
          finish("failed", "closed after #{Pulse.settings.run_timeout_minutes} minutes")
        end
      end
    end

    # Once: stops the shell (bwrap takes the whole sandbox down with it),
    # throws away what it changed and records the outcome.
    def finish(status, error)
      @lock.synchronize do
        return if @finished

        @finished = true
      end
      if @pid
        begin
          Process.kill(:KILL, @pid)
        rescue Errno::ESRCH
        end
        begin
          Process.wait(@pid)
        rescue Errno::ECHILD
        end
      end
      [ @input, @pty ].each do |io|
        io&.close
      rescue IOError
      end
      Rails.application.executor.wrap do
        self.class.discard(@run)
        @run.finish!(status, error:)
      end
      Rails.logger.info("terminal closed: run_id=#{@run.id} status=#{status}")
      @closed.call(@run)
    ensure
      Pulse.running.delete(@run.id)
    end
end
