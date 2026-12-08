require "socket"

module Pulse
  # Serves the live apps' hosts, <slug>.<[live] domain> (see LiveApps): every
  # request for one goes to its app, never to Pulse. Other hosts pass through.
  #
  #   GET /__pulse/auth?ticket=...   a link from POST /api/projects/:id/live/open:
  #                                  sets the app's cookie and redirects to /
  #   anything else                  with that cookie, forwarded to the app
  #
  # Forwarding takes the connection over (rack.hijack): the request goes to the
  # app as it came, minus Pulse's cookie, with `Connection: close`, and the
  # app's bytes come back as they are, so streaming and WebSockets (upgraded
  # connections, kept until either side closes) just work.
  class LiveProxy
    # Not forwarded: about this connection only, or set again here.
    HOP_HEADERS = %w[
      HTTP_CONNECTION HTTP_KEEP_ALIVE HTTP_PROXY_CONNECTION HTTP_PROXY_AUTHORIZATION HTTP_TE HTTP_TRAILER
      HTTP_TRANSFER_ENCODING HTTP_UPGRADE HTTP_VERSION HTTP_CONTENT_LENGTH
    ].freeze
    BUFFER = 64 * 1024

    def initialize(app)
      @app = app
    end

    def call(env)
      live = Pulse.settings.live
      return @app.call(env) unless live.enabled?

      host = env["HTTP_HOST"].to_s.downcase.sub(/:\d+\z/, "")
      return @app.call(env) unless host.end_with?(".#{live.domain}")

      slug = host.delete_suffix(".#{live.domain}")
      Rails.application.executor.wrap { serve(env, slug) }
    end

    private
      def serve(env, slug)
        req = Rack::Request.new(env)
        app = LiveApp.find_by(slug:) or return page(404, "There's no live app here.")
        return authenticate(req, app) if req.path_info == LiveApps::AUTH_PATH

        unless LiveApps.allowed?(req.cookies[LiveApps::COOKIE], app)
          return page(401, "Open this app from its project in Pulse, with the Open button.")
        end
        process = LiveApps.processes[app.project_id]
        upstream = process&.upstream
        unless upstream
          return page(503, app.reload.starting? ? "The app is starting; reload in a moment." : "The app isn't running; start it from its project in Pulse.")
        end

        forward(env, process, upstream)
      end

      # Trades a ticket for the cookie.
      def authenticate(req, app)
        project_id, user_id = LiveApps.take_ticket(req.params["ticket"])
        return page(401, "This link has expired or was used already; open the app from Pulse again.") unless project_id == app.project_id

        cookie = Rack::Utils.set_cookie_header(LiveApps::COOKIE,
          value: LiveApps.cookie_value(project_id, user_id), path: "/", httponly: true, same_site: :lax,
          secure: Pulse.settings.live.scheme == "https", max_age: LiveApps::COOKIE_TTL.to_i)
        [ 302, { "location" => "/", "set-cookie" => cookie, "cache-control" => "no-store", "referrer-policy" => "no-referrer" }, [] ]
      end

      def forward(env, process, (host, port))
        hijack = env["rack.hijack"] or return page(500, "The server can't forward this request.")
        upstream = begin
          Socket.tcp(host, port, connect_timeout: 5)
        rescue SystemCallError, SocketError, IOError
          return page(502, "The app isn't answering.")
        end

        input = env["rack.input"]
        body = input.respond_to?(:size) ? input : StringIO.new(input&.read.to_s)
        body.rewind if body.respond_to?(:rewind)
        client = hijack.call
        process.request_started
        Thread.new do
          upstream.write(request_head(env, body.size))
          IO.copy_stream(body, upstream) if body.size > 0
          pipe(client, upstream)
        rescue IOError, SystemCallError
          nil
        ensure
          [ client, upstream ].each do |io|
            io.close
          rescue IOError, SystemCallError
          end
          process.request_finished
        end
        [ -1, {}, [] ]
      end

      # Bytes both ways until either side is done.
      def pipe(client, upstream)
        done = Queue.new
        copiers = [ [ client, upstream ], [ upstream, client ] ].map do |from, to|
          Thread.new do
            loop { to.write(from.readpartial(BUFFER)) }
          rescue EOFError, IOError, SystemCallError
            nil
          ensure
            done << true
          end
        end
        done.pop
        copiers.each(&:kill)
      end

      def request_head(env, length)
        uri = env["REQUEST_URI"].presence || "#{env["PATH_INFO"]}#{"?#{env["QUERY_STRING"]}" if env["QUERY_STRING"].present?}"
        uri = URI(uri).request_uri if uri.start_with?("http://", "https://")
        headers = env.filter_map do |key, value|
          next unless key.start_with?("HTTP_") && !HOP_HEADERS.include?(key)

          name = key.delete_prefix("HTTP_").split("_").map(&:capitalize).join("-")
          value = strip_cookie(value) if key == "HTTP_COOKIE"
          [ name, value ] unless value.blank?
        end
        headers << [ "Content-Type", env["CONTENT_TYPE"] ] if env["CONTENT_TYPE"].present?
        headers << [ "Content-Length", length.to_s ] if length > 0 || env["CONTENT_LENGTH"].present?
        headers << [ "X-Forwarded-Host", env["HTTP_HOST"] ] unless env["HTTP_X_FORWARDED_HOST"]
        headers << [ "X-Forwarded-Proto", Pulse.settings.live.scheme ] unless env["HTTP_X_FORWARDED_PROTO"]
        if env["HTTP_UPGRADE"].present? && env["HTTP_CONNECTION"].to_s.match?(/\bupgrade\b/i)
          headers << [ "Connection", "Upgrade" ] << [ "Upgrade", env["HTTP_UPGRADE"] ]
        else
          headers << [ "Connection", "close" ]
        end
        "#{env["REQUEST_METHOD"]} #{uri} HTTP/1.1\r\n#{headers.map { |n, v| "#{n}: #{v}\r\n" }.join}\r\n"
      end

      # The app never sees Pulse's cookie.
      def strip_cookie(header)
        header.split(/;\s*/).reject { |c| c.start_with?("#{LiveApps::COOKIE}=") }.join("; ")
      end

      def page(status, text)
        html = <<~HTML
          <!DOCTYPE html>
          <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Pulse live app</title></head>
          <body style="font-family: system-ui, sans-serif; max-width: 36rem; margin: 15vh auto; padding: 0 1rem; color: #333">
          <h1 style="font-size: 1.2rem">Pulse live app</h1><p>#{ERB::Util.html_escape(text)}</p></body></html>
        HTML
        [ status, { "content-type" => "text/html; charset=utf-8", "cache-control" => "no-store" }, [ html ] ]
      end
  end
end
