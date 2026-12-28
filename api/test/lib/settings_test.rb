require "test_helper"

class SettingsTest < ActiveSupport::TestCase
  test "defaults match the packaged config" do
    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32 })
    assert_equal "postgres://pulse@localhost/pulse?host=/var/run/postgresql", s.database_url
    assert_equal "tcp://0.0.0.0:8080", s.bind_url
    assert_equal "*/15 * * * * *", s.dispatch_cron
    assert_equal %w[--permission-mode acceptEdits], s.providers["claude_code"].args
    assert_equal Pulse::Settings::DEFAULT_AGENT_INSTRUCTIONS.strip, s.agent_instructions
  end

  test "the packaged config loads once the installer fills in the secrets" do
    toml = Rails.root.join("packaging/config.toml").read
      .sub("CHANGE_ME_ENCRYPTION_KEY", "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=")
      .sub("CHANGE_ME_JWT_SECRET", "x" * 64)
    s = Pulse::Settings.new(Tomlrb.parse(toml))
    assert_equal Pulse::Settings::DEFAULT_DATABASE_URL, s.database_url
    assert_equal 4, s.max_parallel_runs
    assert_equal "gemini", s.providers["gemini"].command
  end

  test "reads the scheduler limits under their pre-rename names" do
    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32,
      "scheduler" => { "max_parallel_tasks" => 2, "task_timeout_minutes" => 5 } })
    assert_equal [ 2, 5 ], [ s.max_parallel_runs, s.run_timeout_minutes ]
  end

  test "an empty agent_instructions turns them off" do
    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32, "agent_instructions" => "" })
    assert_equal "", s.agent_instructions
  end

  test "run limits have defaults and can be turned off" do
    base = { "encryption_key" => "k", "jwt_secret" => "x" * 32 }
    runs = Pulse::Settings.new(base).runs
    assert_equal [ 150, 20, 40, 10, true ], [ runs.max_turns, runs.max_budget_usd, runs.max_files, runs.max_deletions, runs.check_secrets ]
    assert_includes runs.protected_paths, "**/.env*"

    runs = Pulse::Settings.new(base.merge("runs" => { "max_turns" => 0, "protected_paths" => [ "infra/**/*" ] })).runs
    assert_equal [ 0, [ "infra/**/*" ] ], [ runs.max_turns, runs.protected_paths ]
    assert_raises(ArgumentError) { Pulse::Settings.new(base.merge("runs" => { "max_files" => "many" })) }
  end

  test "live apps are off without a domain" do
    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32, "projects_dir" => "/srv/pulse/projects" })
    refute s.live.enabled?
    assert_equal [ "https", 3, 60, 600, Pathname("/srv/pulse/live") ],
      [ s.live.scheme, s.live.max_apps, s.live.idle_minutes, s.live.start_timeout_seconds, s.live.dir ]

    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32,
      "live" => { "domain" => "*.Live.Example.com.", "max_apps" => 5 } })
    assert s.live.enabled?
    assert_equal [ "live.example.com", 5 ], [ s.live.domain, s.live.max_apps ]
    assert_equal "https://shop.live.example.com", s.live.url("shop")
    assert_equal "http://shop.live.localhost:3003", s.live.with(domain: "live.localhost", scheme: "http", port: 3003).url("shop")
    assert_raises(ArgumentError) do
      Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32, "live" => { "scheme" => "ftp" } })
    end
  end

  test "rejects a short jwt_secret" do
    assert_raises(ArgumentError) { Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "short" }) }
  end
end
