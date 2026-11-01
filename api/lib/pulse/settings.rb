require "pathname"
require "tomlrb"

module Pulse
  # The TOML config file (/etc/pulse/config.toml when installed).
  # PULSE_DATABASE_URL and PULSE_LISTEN override the file.
  class Settings
    # Local PostgreSQL over its Unix socket with peer auth: the `pulse` OS user
    # logs in as the `pulse` role without a password. Set up by the installer.
    DEFAULT_DATABASE_URL = "postgres://pulse@localhost/pulse?host=/var/run/postgresql".freeze

    DEFAULT_PATHS = {
      "production" => "/etc/pulse/config.toml",
      "development" => File.expand_path("../../../dev.toml", __dir__),
      "test" => File.expand_path("../../test/pulse.toml", __dir__)
    }.freeze

    ProviderCommand = Data.define(:command, :args)

    attr_reader :path, :listen, :database_url, :encryption_key, :jwt_secret, :jwt_ttl_hours,
      :allow_registration, :projects_dir, :dispatch_cron, :max_parallel_tasks,
      :task_timeout_minutes, :git_author_name, :git_author_email, :providers

    def self.current
      @current ||= load(ENV["PULSE_CONFIG"] || DEFAULT_PATHS.fetch(env))
    end

    def self.env
      ENV["RAILS_ENV"] || ENV["RACK_ENV"] || "development"
    end

    def self.load(path)
      raise ArgumentError, "config file not found: #{path}" unless File.file?(path)
      new(Tomlrb.load_file(path), path:)
    rescue Tomlrb::ParseError => e
      raise ArgumentError, "parse #{path}: #{e.message}"
    end

    def initialize(data, path: nil)
      scheduler = data.fetch("scheduler", {})
      git = data.fetch("git", {})
      providers = data.fetch("providers", {})

      @path = path
      @listen = ENV["PULSE_LISTEN"] || data.fetch("listen", "0.0.0.0:8080")
      @database_url = ENV["PULSE_DATABASE_URL"] || data.fetch("database_url", DEFAULT_DATABASE_URL)
      # Base64-encoded 32-byte key used to encrypt provider and git tokens at rest.
      @encryption_key = data.fetch("encryption_key") { raise ArgumentError, "encryption_key is required" }
      # Secret used to sign login tokens (JWT).
      @jwt_secret = data.fetch("jwt_secret") { raise ArgumentError, "jwt_secret is required" }
      @jwt_ttl_hours = data.fetch("jwt_ttl_hours", 24 * 7)
      @allow_registration = data.fetch("allow_registration", true)
      # Where project repositories are cloned, one `<repo-name>` folder each;
      # relative to the config file. Defaults to `$HOME/dev/pulse`.
      @projects_dir = Pathname(data.fetch("projects_dir") { File.join(ENV.fetch("HOME", "/var/lib/pulse"), "dev", "pulse") })
        .expand_path(path ? File.dirname(path) : Dir.pwd)
      # Cron spec (with seconds) for the job that picks up queued tasks.
      @dispatch_cron = scheduler.fetch("dispatch_cron", "*/15 * * * * *")
      # Upper bound on tasks running at once across all projects.
      @max_parallel_tasks = scheduler.fetch("max_parallel_tasks", 4)
      @task_timeout_minutes = scheduler.fetch("task_timeout_minutes", 60)
      @git_author_name = git.fetch("author_name", "Pulse")
      @git_author_email = git.fetch("author_email", "pulse@localhost")
      @providers = {
        "claude_code" => provider(providers["claude_code"], "claude", %w[--permission-mode acceptEdits]),
        "gemini" => provider(providers["gemini"], "gemini", %w[--yolo])
      }

      raise ArgumentError, "jwt_secret must be at least 32 characters" if jwt_secret.length < 32
    end

    # host:port for Puma; a bare IPv6 address is already bracketed in the config.
    def bind_url
      "tcp://#{listen}"
    end

    private
      # Extra `args` are added before the prompt, e.g. permission flags.
      def provider(section, command, args)
        section ||= {}
        ProviderCommand.new(command: section.fetch("command", command), args: section.fetch("args", args))
      end
  end
end
