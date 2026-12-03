module Pulse
  # CORS for the API (`/api`, `/healthz`), so the desktop and mobile apps, which
  # serve the web app from their own origin, can call a Pulse server. Logins use a
  # Bearer token, never cookies, so no credentials are allowed. The web app served
  # by Pulse itself is same-origin and doesn't need any of this.
  class Cors
    # Tauri (Windows/Android: http(s)://tauri.localhost, macOS/Linux: tauri://localhost)
    # and Capacitor (Android: http(s)://localhost, iOS: capacitor://localhost).
    APP_ORIGINS = %w[
      tauri://localhost
      http://tauri.localhost
      https://tauri.localhost
      capacitor://localhost
      http://localhost
      https://localhost
    ].freeze

    # `tauri dev` loads the web app from the Vite dev server.
    DEV_ORIGINS = %w[http://localhost:5173].freeze

    ALLOW_HEADERS = "Authorization, Content-Type".freeze
    ALLOW_METHODS = "GET, POST, PUT, PATCH, DELETE, OPTIONS".freeze

    def self.default_origins
      APP_ORIGINS + (Settings.env == "development" ? DEV_ORIGINS : []) + Pulse.settings.cors_origins
    end

    def initialize(app, origins = self.class.default_origins)
      @app = app
      @origins = origins.map { |o| o.to_s.chomp("/") }.to_set
    end

    def call(env)
      origin = env["HTTP_ORIGIN"]
      return @app.call(env) unless origin && backend_path?(env["PATH_INFO"].to_s)

      allowed = @origins.include?(origin)
      if env["REQUEST_METHOD"] == "OPTIONS" && env["HTTP_ACCESS_CONTROL_REQUEST_METHOD"]
        headers = { "vary" => "Origin" }
        headers.merge!(preflight_headers(origin)) if allowed
        return [ allowed ? 204 : 403, headers, [] ]
      end

      status, headers, body = @app.call(env)
      headers["vary"] = [ headers["vary"], "Origin" ].compact.join(", ")
      headers["access-control-allow-origin"] = origin if allowed
      [ status, headers, body ]
    end

    private
      def backend_path?(path)
        path == "/api" || path.start_with?("/api/") || path == "/healthz"
      end

      def preflight_headers(origin)
        {
          "access-control-allow-origin" => origin,
          "access-control-allow-methods" => ALLOW_METHODS,
          "access-control-allow-headers" => ALLOW_HEADERS,
          "access-control-max-age" => "86400"
        }
      end
  end
end
