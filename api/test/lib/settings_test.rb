require "test_helper"

class SettingsTest < ActiveSupport::TestCase
  test "defaults match the packaged config" do
    s = Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "x" * 32 })
    assert_equal "postgres://pulse@localhost/pulse?host=/var/run/postgresql", s.database_url
    assert_equal "tcp://0.0.0.0:8080", s.bind_url
    assert_equal "*/15 * * * * *", s.dispatch_cron
    assert_equal %w[--permission-mode acceptEdits], s.providers["claude_code"].args
  end

  test "the packaged config loads once the installer fills in the secrets" do
    toml = Rails.root.join("packaging/config.toml").read
      .sub("CHANGE_ME_ENCRYPTION_KEY", "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=")
      .sub("CHANGE_ME_JWT_SECRET", "x" * 64)
    s = Pulse::Settings.new(Tomlrb.parse(toml))
    assert_equal Pulse::Settings::DEFAULT_DATABASE_URL, s.database_url
    assert_equal 4, s.max_parallel_tasks
    assert_equal "gemini", s.providers["gemini"].command
  end

  test "rejects a short jwt_secret" do
    assert_raises(ArgumentError) { Pulse::Settings.new({ "encryption_key" => "k", "jwt_secret" => "short" }) }
  end
end
