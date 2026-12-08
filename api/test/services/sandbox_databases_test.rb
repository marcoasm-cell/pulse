require "test_helper"

class SandboxDatabasesTest < ActiveSupport::TestCase
  setup do
    @tmp = Dir.mktmpdir("pulse-databases-test")
    @original = Pulse.settings.sandbox
  end

  teardown do
    Pulse.settings.instance_variable_set(:@sandbox, @original)
    # Outside a sandbox nothing takes the servers down: stop what the script started.
    system("pkill", "-KILL", "-f", @tmp, out: File::NULL, err: File::NULL)
    FileUtils.rm_rf(@tmp)
  end

  def installed?(*commands)
    commands.any? { |c| system("sh", "-c", "command -v #{c} || ls #{c}", out: File::NULL, err: File::NULL) }
  end

  # The script as Sandbox.command runs it, without the sandbox: [output, status].
  def run_script(engines, command)
    env, argv = SandboxDatabases.wrap(engines, [ "sh", "-c", command ])
    Open3.capture2e(env.merge("PULSE_DB_ROOT" => File.join(@tmp, "db")), *argv)
  end

  test "each database gets its own port and the run's password; the first is DATABASE_URL" do
    env = SandboxDatabases.env(%w[mysql postgres])
    password = env["PGPASSWORD"]
    assert_match(/\A[A-Za-z0-9]{24}\z/, password)
    assert_equal password, env["MYSQL_PWD"]
    refute_equal env["PGPORT"], env["MYSQL_TCP_PORT"]
    assert_equal "mysql://app:#{password}@127.0.0.1:#{env["MYSQL_TCP_PORT"]}/app", env["MYSQL_URL"]
    assert_equal "postgres://app:#{password}@127.0.0.1:#{env["PGPORT"]}/app", env["POSTGRES_URL"]
    assert_equal env["MYSQL_URL"], env["DATABASE_URL"]
    assert_equal %w[127.0.0.1 app app], env.values_at("PGHOST", "PGUSER", "PGDATABASE")
    refute_equal password, SandboxDatabases.env(%w[postgres])["PGPASSWORD"], "a new password every time"
  end

  test "the sandbox starts the project's databases before the command" do
    Pulse.settings.instance_variable_set(:@sandbox, @original.with(enabled: true, homes_dir: Pathname(@tmp)))
    project = Data.define(:id, :dir, :databases).new(id: 1, dir: Pathname(@tmp), databases: %w[postgres])
    _, argv, = Sandbox.command(project, %w[npm test], env: { "TOKEN" => "t" })
    vars = argv.each_cons(3).select { |a, _, _| a == "--setenv" }.to_h { |_, k, v| [ k, v ] }
    assert_match(%r{\Apostgres://app:\w+@127\.0\.0\.1:\d+/app\z}, vars["DATABASE_URL"])
    assert_equal "t", vars["TOKEN"]
    assert_equal [ "/bin/sh", "-c", SandboxDatabases::SCRIPT, "pulse-databases", "postgres", "npm", "test" ],
      argv.drop(argv.index("--") + 1)

    _, argv, = Sandbox.command(project.with(databases: []), %w[npm test])
    assert_equal %w[npm test], argv.drop(argv.index("--") + 1)

    Pulse.settings.instance_variable_set(:@sandbox, @original.with(enabled: false))
    assert_equal [ { "TOKEN" => "t" }, %w[npm test], @tmp ], Sandbox.command(project, %w[npm test], env: { "TOKEN" => "t" })
  end

  test "agents are told about them" do
    assert_nil SandboxDatabases.prompt_note([])
    assert_equal "Temporary databases are running for this run, empty and thrown away afterwards: " \
      "PostgreSQL in POSTGRES_URL and MySQL in MYSQL_URL, the first also in DATABASE_URL. " \
      "Their user can create more databases, e.g. for tests.", SandboxDatabases.prompt_note(%w[postgres mysql])
  end

  test "starts PostgreSQL" do
    skip "PostgreSQL isn't installed" unless installed?("/usr/lib/postgresql/*/bin/initdb", "initdb")

    out, status = run_script(%w[postgres], 'psql -tA -c "SELECT current_user, current_database()" && ' \
      'psql -tA -c "CREATE DATABASE app_test" && psql "$DATABASE_URL" -tA -c "SELECT 1"')
    assert status.success?, out
    assert_match(/PostgreSQL ready on 127\.0\.0\.1:\d+, database app.*^app\|app$.*^CREATE DATABASE$.*^1$/m, out)
  end

  test "starts MySQL or MariaDB" do
    skip "MySQL/MariaDB isn't installed" unless installed?("mariadbd", "mysqld", "/usr/sbin/mysqld", "/usr/sbin/mariadbd")

    out, status = run_script(%w[mysql], 'mysql --protocol=tcp -uapp -N -e "SELECT current_user(), database(); CREATE DATABASE app_test" app')
    assert status.success?, out
    assert_match(/MySQL ready on 127\.0\.0\.1:\d+, database app.*^app@%\tapp$/m, out)
  end

  test "fails the command when a database doesn't start" do
    out, status = Open3.capture2e({ "PULSE_DB_ROOT" => File.join(@tmp, "db") },
      "/bin/sh", "-c", SandboxDatabases::SCRIPT, "pulse-databases", "oracle", "echo", "ran")
    refute status.success?
    assert_equal "pulse: unknown database: oracle\n", out
  end
end
