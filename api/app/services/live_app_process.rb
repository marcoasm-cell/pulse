require "socket"

# One run of a live app (see LiveApps): checks `dev` out in the app's folder,
# runs the project's setup and start commands in the sandbox, waits for the app
# to listen on its port, then watches it until it exits, is stopped or idles
# for [live] idle_minutes. Records each step on the LiveApp row.
class LiveAppProcess
  # Keep at most this much of the app's output.
  MAX_LOG_BYTES = 256 * 1024
  # How long a stop waits for the app to be gone.
  STOP_WAIT = 10

  # $1 the setup command line (may be empty), $2 the start one, which replaces
  # the shell: stopping the app stops what it started.
  START_SCRIPT = <<~'SH'.freeze
    if [ -n "$1" ]; then
        printf 'pulse: setup: %s\n' "$1" >&2
        sh -c "$1" || { status=$?; printf 'pulse: setup failed (exit status %s)\n' "$status" >&2; exit "$status"; }
    fi
    printf 'pulse: start: %s\n' "$2" >&2
    exec sh -c "$2"
  SH

  class Failure < StandardError; end

  attr_reader :app

  def initialize(app)
    @app = app
    @project = app.project
    @port = app.port
    @log = "".b
    @log_lock = Mutex.new
    @stop = Concurrent::Event.new
    @done = Concurrent::Event.new
    @stop_error = nil
    @connections = Concurrent::AtomicFixnum.new
    @last_request = monotonic
  end

  def start
    Thread.new do
      run
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  # Asks it to stop, and waits a little for it to be gone: whether it is.
  def stop(error: nil)
    @stop_error = error
    @stop.set
    @done.wait(STOP_WAIT)
  end

  # Where Pulse::LiveProxy forwards to, while it's running.
  def upstream
    [ @upstream_host, @port ] if @upstream_host && !@done.set?
  end

  # Every request through the proxy: an app with requests or open
  # connections (WebSockets) isn't idle.
  def request_started
    @last_request = monotonic
    @connections.increment
  end

  def request_finished
    @last_request = monotonic
    @connections.decrement
  end

  def log
    @log_lock.synchronize { AgentRunner.tail(@log, MAX_LOG_BYTES) }
  end

  private
    def settings = Pulse.settings.live

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    def run
      Rails.logger.info("live app starting: project_id=#{@project.id} port=#{@port}")
      sha = checkout
      @app.update!(commit_sha: sha)
      return finish("stopped", @stop_error) if @stop.set?

      spawn_app
      wait_until_listening or return
      @app.update!(status: "running")
      Rails.logger.info("live app running: project_id=#{@project.id} port=#{@port} commit=#{sha}")
      watch
    rescue Failure, Git::Error => e
      finish("failed", e.message)
    rescue => e
      Rails.logger.error("live app crashed: project_id=#{@project.id} #{e.class}: #{e.message}")
      finish("failed", e.message)
    end

    # `dev` as on the remote, in the app's own folder; its ignored files
    # (dependencies, builds) are kept for the next start. Returns the commit.
    def checkout
      dir = LiveApps.dir_for(@project)
      auth = @project.git_auth
      append("pulse: checking out #{Project::WORK_BRANCH}\n")
      if dir.join(".git").directory?
        Git.set_origin(dir, @project.repo_url)
        Git.sync(dir, Project::WORK_BRANCH, auth)
      else
        FileUtils.rm_rf(dir)
        FileUtils.mkdir_p(dir.parent)
        Git.clone(dir.parent, @project.repo_url, Project::WORK_BRANCH, dir, auth)
      end
      Git.resolve(dir, "HEAD")
    end

    def spawn_app
      env, argv, chdir = Sandbox.command(@project,
        [ "/bin/sh", "-c", START_SCRIPT, "pulse-live", @project.live_setup.to_s, @project.live_start ],
        env: { "PORT" => @port.to_s, "PULSE_LIVE_URL" => @app.url, "PULSE_LIVE_HOST" => @app.host },
        workdir: LiveApps.dir_for(@project))
      out_r, out_w = IO.pipe
      # Own process group, so stopping it also stops anything it spawned (and
      # bwrap takes down the whole sandbox, databases included).
      @pid = begin
        Process.spawn(env, *argv, chdir:, pgroup: true, in: File::NULL, out: out_w, err: out_w)
      rescue SystemCallError => e
        raise Failure, "could not start the app: #{e.message}"
      ensure
        out_w.close
      end
      @reader = Thread.new do
        loop { append(out_r.readpartial(16 * 1024)) }
      rescue EOFError, IOError
        out_r.close
      end
      @waiter = Process.detach(@pid)
    end

    # Until the app answers on its port: false when it exits, times out or is
    # stopped first (and it's finished).
    def wait_until_listening
      deadline = monotonic + settings.start_timeout_seconds
      loop do
        if (@upstream_host = listening_host)
          return true
        elsif @waiter.join(0.5)
          finish("failed", "exited before listening on PORT #{@port} (#{exit_status})")
        elsif @stop.set?
          finish("stopped", @stop_error)
        elsif monotonic > deadline
          finish("failed", "didn't listen on PORT #{@port} within #{settings.start_timeout_seconds} seconds")
        else
          next
        end
        return false
      end
    end

    # 127.0.0.1, or ::1 for servers that only listen on IPv6's localhost.
    def listening_host
      %w[127.0.0.1 ::1].find do |host|
        Socket.tcp(host, @port, connect_timeout: 0.5).close
        true
      rescue SystemCallError, SocketError, IOError
        false
      end
    end

    def watch
      idle = settings.idle_minutes.to_f * 60
      loop do
        if @waiter.join(1)
          return finish("failed", "exited (#{exit_status})")
        elsif @stop.set?
          return finish("stopped", @stop_error)
        elsif idle > 0 && @connections.value <= 0 && monotonic - @last_request > idle && !public?
          return finish("stopped", "stopped after #{settings.idle_minutes} minutes without requests")
        end
      end
    end

    # As it is now: it can change while the app runs.
    def public?
      Project.where(id: @project.id).pick(:live_public)
    end

    def exit_status
      status = @waiter.value
      status.exitstatus ? "exit status #{status.exitstatus}" : "signal #{status.termsig}"
    end

    # Stops what's left of it and records how it ended.
    def finish(status, error)
      @upstream_host = nil
      if @pid
        begin
          Process.kill(:KILL, -@pid)
        rescue Errno::ESRCH, Errno::EPERM
        end
        @waiter&.join
        @reader&.join(2)
      end
      append("pulse: #{status}#{": #{error}" if error}\n")
      @app.update!(status:, error:, port: nil, stopped_at: Time.current, log:)
      Rails.logger.info("live app #{status}: project_id=#{@project.id}#{" error=#{error}" if error}")
    ensure
      LiveApps.processes.delete_pair(@project.id, self)
      @done.set
    end

    def append(data)
      @log_lock.synchronize do
        @log << data.b
        @log = @log.byteslice(-MAX_LOG_BYTES, MAX_LOG_BYTES) if @log.bytesize > 2 * MAX_LOG_BYTES
      end
    end
end
