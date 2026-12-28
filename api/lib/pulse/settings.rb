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

    # Put before every run's prompt so the agent knows how Pulse runs it.
    DEFAULT_AGENT_INSTRUCTIONS = <<~TEXT.freeze
      You are running as an agent for a developer using Pulse, inside a project's git repository.
      This run is non-interactive: you cannot ask questions, so make reasonable assumptions and state them in your final reply. The developer reads that reply and can start a follow-up run.
      Do only what was asked, with small and focused changes that follow the existing code style. Don't refactor, rename or fix anything else you come across: mention it in your final reply.
      Never delete, skip or weaken tests to make them pass.
      Check your changes when you can (tests, type checks, a build). If the same problem still isn't solved after 3 attempts, stop: undo what didn't work and explain what's blocking you, instead of trying unrelated workarounds.
      Unless the task is about them, leave deployment, CI and environment files alone. Never write passwords, tokens or keys to files.
      Do not commit, push, or switch branches: Pulse commits every file left in the project folder when you finish, checks the changes and pushes them, or holds them for the developer to approve. Do not leave temporary files behind, and do not change files outside the project folder.
      End with a short summary of what you changed, what you tested and what you couldn't test, and anything left unfinished.
    TEXT

    ProviderCommand = Data.define(:command, :args)

    # How agent runs are isolated (see Sandbox): bubblewrap at `bwrap`, with
    # `paths` also visible (read-only) besides the system, and each project's
    # home under `homes_dir`.
    SandboxSettings = Data.define(:enabled, :bwrap, :paths, :homes_dir)

    # Live apps (see LiveApps): each project's on https://<slug>.<domain>, off
    # without a domain. `port` is for browsers reaching Pulse on another than the
    # scheme's (development). `dir` holds their checkouts, one per project.
    LiveSettings = Data.define(:domain, :scheme, :port, :max_apps, :idle_minutes, :start_timeout_seconds, :dir) do
      def enabled? = !domain.nil?

      def url(slug) = "#{scheme}://#{slug}.#{domain}#{":#{port}" if port}"
    end

    # What keeps an agent run in check. Claude Code stops after `max_turns` or
    # `max_budget_usd`; changes over `max_files` or `max_deletions`, to
    # `protected_paths` (globs) or with what looks like a secret are held for
    # someone to approve (see RunGuard). 0 turns a limit off.
    RunSettings = Data.define(:max_turns, :max_budget_usd, :max_files, :max_deletions, :protected_paths, :check_secrets)

    # Files that decide how a project is built, deployed or configured.
    DEFAULT_PROTECTED_PATHS = %w[
      .github/**/* .gitea/**/* .forgejo/**/* .gitlab-ci.yml **/deploy.sh **/Dockerfile* **/docker-compose*.{yml,yaml}
      **/compose.{yml,yaml} **/compose.*.{yml,yaml} **/.env*
    ].freeze

    attr_reader :path, :listen, :database_url, :encryption_key, :jwt_secret, :jwt_ttl_hours,
      :allow_registration, :projects_dir, :dispatch, :dispatch_cron, :max_parallel_runs,
      :run_timeout_minutes, :git_author_name, :git_author_email, :providers, :agent_instructions, :sandbox,
      :cors_origins, :live, :runs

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
      # Whether the server starts the dispatcher, the job that picks up queued
      # runs; off, runs stay queued.
      @dispatch = scheduler.fetch("dispatch", true)
      # Cron spec (with seconds) for the job that picks up queued runs.
      @dispatch_cron = scheduler.fetch("dispatch_cron", "*/15 * * * * *")
      # Upper bound on runs in progress at once across all projects.
      # The `*_tasks` names are from before tasks were renamed to agent runs.
      @max_parallel_runs = scheduler.fetch("max_parallel_runs") { scheduler.fetch("max_parallel_tasks", 4) }
      @run_timeout_minutes = scheduler.fetch("run_timeout_minutes") { scheduler.fetch("task_timeout_minutes", 60) }
      @git_author_name = git.fetch("author_name", "Pulse")
      @git_author_email = git.fetch("author_email", "pulse@localhost")
      @providers = {
        "claude_code" => provider(providers["claude_code"], "claude", %w[--permission-mode acceptEdits]),
        "gemini" => provider(providers["gemini"], "gemini", %w[--yolo])
      }
      # Empty to send the prompts as they are.
      @agent_instructions = data.fetch("agent_instructions", DEFAULT_AGENT_INSTRUCTIONS).strip
      @sandbox = sandbox_settings(data.fetch("sandbox", {}), path)
      # Other web origins allowed to call the API (CORS), besides the desktop and
      # mobile apps, which always are.
      @cors_origins = Array(data.fetch("cors_origins", []))
      @live = live_settings(data.fetch("live", {}), path)
      @runs = run_settings(data.fetch("runs", {}))

      raise ArgumentError, "jwt_secret must be at least 32 characters" if jwt_secret.length < 32
    end

    # host:port for Puma; a bare IPv6 address is already bracketed in the config.
    def bind_url
      "tcp://#{listen}"
    end

    private
      # On unless turned off: runs fail rather than run without it.
      def sandbox_settings(section, path)
        base = path ? File.dirname(path) : Dir.pwd
        SandboxSettings.new(
          enabled: section.fetch("enabled", true),
          bwrap: section.fetch("bwrap", "bwrap"),
          paths: Array(section.fetch("paths", [])).map { |p| File.expand_path(p, base) },
          homes_dir: Pathname(section.fetch("homes_dir") { projects_dir.parent.join("sandbox").to_s }).expand_path(base)
        )
      end

      def live_settings(section, path)
        base = path ? File.dirname(path) : Dir.pwd
        # Plain Ruby: puma.rb loads this before Rails, so no ActiveSupport (#presence).
        domain = section["domain"].to_s.strip.downcase.delete_prefix("*.").delete_suffix(".")
        domain = nil if domain.empty?
        scheme = section.fetch("scheme", "https")
        raise ArgumentError, "[live] scheme must be http or https" unless %w[http https].include?(scheme)

        LiveSettings.new(
          domain:,
          scheme:,
          port: section["port"],
          max_apps: section.fetch("max_apps", 3),
          idle_minutes: section.fetch("idle_minutes", 60),
          start_timeout_seconds: section.fetch("start_timeout_seconds", 600),
          dir: Pathname(section.fetch("dir") { projects_dir.parent.join("live").to_s }).expand_path(base)
        )
      end

      def run_settings(section)
        limits = { max_turns: 150, max_budget_usd: 20, max_files: 40, max_deletions: 10 }.to_h do |name, default|
          value = section.fetch(name.to_s, default)
          raise ArgumentError, "[runs] #{name} must be a number, 0 for no limit" unless value.is_a?(Numeric) && value >= 0
          [ name, value ]
        end
        RunSettings.new(**limits, protected_paths: Array(section.fetch("protected_paths", DEFAULT_PROTECTED_PATHS)),
          check_secrets: section.fetch("check_secrets", true))
      end

      # Extra `args` are added before the prompt, e.g. permission flags.
      def provider(section, command, args)
        section ||= {}
        ProviderCommand.new(command: section.fetch("command", command), args: section.fetch("args", args))
      end
  end
end
