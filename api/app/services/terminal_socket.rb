require "websocket/driver"

# The WebSocket a web terminal talks over (GET /api/terminal/:ticket), a Rack
# app on the hijacked connection. The ticket from POST
# /api/projects/:id/terminal is the authentication: secret, one use, 30 seconds.
#
# Browser → Pulse, text frames: {"t": "i", "d": "<input>"} or
# {"t": "r", "c": cols, "r": rows}. Pulse → browser: the shell's output in
# binary frames, then {"t": "exit", "status": ..., "error": ...} when it ends.
class TerminalSocket
  def call(env)
    unless WebSocket::Driver.websocket?(env) && env["rack.hijack"]
      return [ 426, { "content-type" => "text/plain" }, [ "WebSocket required" ] ]
    end

    ticket = env.dig("action_dispatch.request.path_parameters", :ticket)
    run = Rails.application.executor.wrap { TerminalSession.take(ticket) }
    return [ 404, { "content-type" => "text/plain" }, [ "unknown or used ticket" ] ] unless run

    io = env["rack.hijack"].call
    Connection.new(env, io, run).start
    [ -1, {}, [] ]
  end

  # What websocket-driver writes to and reads the handshake from.
  class Connection
    attr_reader :env, :url

    def initialize(env, io, run)
      @env = env
      @io = io
      @run = run
      https = env["HTTP_X_FORWARDED_PROTO"] == "https" || env["rack.url_scheme"] == "https"
      @url = "#{https ? "wss" : "ws"}://#{env["HTTP_HOST"]}#{env["REQUEST_URI"]}"
      # Reentrant: frames are sent from the reader's callbacks and the shell's output thread.
      @lock = Monitor.new
      @driver = WebSocket::Driver.rack(self, max_length: 1 << 20)
    end

    def write(data)
      @io.write(data)
    rescue IOError, SystemCallError
      nil
    end

    def start
      @session = TerminalSession.new(@run,
        output: ->(bytes) { @lock.synchronize { @driver.binary(bytes.b) } },
        closed: ->(run) { closed(run) })
      @driver.on(:open) { @session.start }
      @driver.on(:message) { |e| message(e.data) }
      @driver.on(:close) { @session.disconnected }
      @lock.synchronize { @driver.start }
      Thread.new { read }
    end

    private
      def read
        loop do
          data = @io.readpartial(16 * 1024)
          @lock.synchronize { @driver.parse(data) }
        end
      rescue EOFError, IOError, SystemCallError
        @session.disconnected
      end

      def message(data)
        msg = JSON.parse(data)
        case msg["t"]
        when "i" then @session.input(msg["d"].to_s)
        when "r" then @session.resize(msg["c"], msg["r"])
        end
      rescue JSON::ParserError
        nil
      end

      def closed(run)
        @lock.synchronize do
          @driver.text({ t: "exit", status: run.status, error: run.error }.to_json)
          @driver.close
        end
        begin
          @io.close
        rescue IOError
        end
      end
  end
end
