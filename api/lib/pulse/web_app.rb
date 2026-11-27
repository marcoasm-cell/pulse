require "action_dispatch/middleware/static"

# Rack doesn't know the PWA manifest's type; browsers want it to install the app.
Rack::Mime::MIME_TYPES[".webmanifest"] ||= "application/manifest+json"

module Pulse
  # Serves the web app (`web/build`) on the API's port: a static file if one
  # matches, otherwise `index.html` so the client-side router can handle the
  # path. `/api` and `/healthz` go to Rails.
  class WebApp
    def initialize(app, root)
      @app = app
      @root = root
      @files = ActionDispatch::FileHandler.new(root, headers: {})
    end

    def call(env)
      req = Rack::Request.new(env)
      return @app.call(env) unless (req.get? || req.head?) && !backend_path?(req.path_info)

      if req.path_info != "/" && (res = @files.attempt(env))
        # SvelteKit content-hashes everything under _app/immutable.
        immutable = req.path_info.start_with?("/_app/immutable/")
        res[1]["cache-control"] = immutable ? "public, max-age=31536000, immutable" : "no-cache"
        return res
      end

      index = File.join(@root, "index.html")
      return [ 404, { "content-type" => "text/plain" }, [ "web app not built" ] ] unless File.file?(index)

      body = req.head? ? [] : [ File.binread(index) ]
      [ 200, { "content-type" => "text/html; charset=utf-8", "cache-control" => "no-cache" }, body ]
    end

    private
      def backend_path?(path)
        path == "/api" || path.start_with?("/api/") || path == "/healthz"
      end
  end
end
