require "test_helper"

# Runs with bubblewrap from PULSE_TEST_BWRAP or the PATH; skipped without it.
class SandboxTest < ActiveSupport::TestCase
  BWRAP = ENV["PULSE_TEST_BWRAP"].presence || begin
    path = `command -v bwrap 2>/dev/null`.strip
    path.presence
  end

  setup do
    skip "bubblewrap not installed (set PULSE_TEST_BWRAP)" unless BWRAP

    @tmp = Dir.mktmpdir("pulse-sandbox-test")
    @original = Pulse.settings.sandbox
    use_sandbox(bwrap: BWRAP)
    @url = create_remote(@tmp)
    @user = User.register!(email: "ana@example.com", name: "Ana", password: "password123")
    @user.settings.update!(token: "sk-ant-api-123")
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    next unless BWRAP

    Pulse.settings.instance_variable_set(:@sandbox, @original)
    FileUtils.rm_rf(@project.dir) if @project
    FileUtils.rm_rf(@tmp)
  end

  def use_sandbox(**changes)
    # The fake provider lives in test/: visible read-only, like a CLI installed outside /usr.
    sandbox = @original.with(enabled: true, paths: [ __dir__.sub(%r{/services\z}, "") ],
      homes_dir: Pathname(@tmp).join("sandbox"), **changes)
    Pulse.settings.instance_variable_set(:@sandbox, sandbox)
  end

  def run_task(prompt)
    run = AgentRun.create!(user: @user, project: @project, prompt:, provider: "claude_code", status: "running")
    AgentRunner.new(run).run
    run.reload
  end

  test "starts" do
    Sandbox.check!
  end

  test "the agent only reaches the project, its own home and its token" do
    # Next to the clones, like the service user's home with its SSH keys and other projects.
    secret = Pulse.settings.projects_dir.parent.join("secret-#{SecureRandom.hex(4)}.toml").to_s
    File.write(secret, "encryption_key = 'x'")
    ENV["PULSE_SANDBOX_TEST"] = "leak"

    run = run_task("probe #{secret}")
    assert run.completed?, run.error
    probe = sh(@url, "show", "dev:probe.txt").lines.to_h { |l| l.chomp.split("=", 2) }
    assert_equal({ "pwd" => "/workspace", "home" => "/home/agent", "secret" => "hidden", "pulse_env" => "0",
      "git" => "read-only", "token" => "sk-ant-api-123" }, probe.except("processes"))
    assert_operator probe["processes"].to_i, :<=, 5, "only the sandbox's own processes"
    assert_not File.exist?(@project.dir.join(".git/hooks/post-commit"))
    assert Sandbox.home_for(@project).directory?, "the project's home is kept for the next run"
  ensure
    ENV.delete("PULSE_SANDBOX_TEST")
    FileUtils.rm_f(secret) if secret
  end

  test "commands run in the sandbox, without any token" do
    secret = Pulse.settings.projects_dir.parent.join("secret-#{SecureRandom.hex(4)}.toml").to_s
    File.write(secret, "encryption_key = 'x'")
    line = "pwd; cat #{secret} || echo hidden; echo token=$ANTHROPIC_API_KEY; touch .git/hooks/x || echo git read-only"
    run = AgentRun.create!(user: @user, project: @project, kind: "command", command_name: "probe", prompt: line, status: "running")
    AgentRunner.new(run).run
    run.reload
    assert run.completed?, run.error
    assert_equal [ "/workspace", "hidden", "token=", "git read-only" ], run.result.lines.map(&:chomp).reject { |l| l.include?("No such file") || l.include?("Read-only") }
  ensure
    FileUtils.rm_f(secret) if secret
  end

  test "terminals are a shell in the sandbox" do
    secret = Pulse.settings.projects_dir.parent.join("secret-#{SecureRandom.hex(4)}.toml").to_s
    File.write(secret, "encryption_key = 'x'")
    run, ticket = TerminalSession.open(@project, @user)
    assert_equal run, TerminalSession.take(ticket)
    output = +""
    closed = Concurrent::Event.new
    session = TerminalSession.new(run, output: ->(bytes) { output << bytes }, closed: ->(_) { closed.set })
    session.start
    session.input("pwd; cat #{secret} || echo hid''den; tty; exit\n")
    assert closed.wait(10), "the shell exited"
    assert_match(%r{\r/workspace\r\n}, output)
    assert_includes output, "\r\nhidden\r\n"
    # A terminal of its own: bwrap shows the PTY as /dev/console.
    assert_match(%r{\r\n/dev/(console|pts/\d+)\r\n}, output)
    assert_equal "completed", run.reload.status
  ensure
    FileUtils.rm_f(secret) if secret
  end

  test "runs fail when the sandbox can't start, instead of running without it" do
    use_sandbox(bwrap: File.join(@tmp, "no-bwrap"))
    run = run_task("write out.txt")
    assert run.failed?
    assert_match(/no-bwrap/, run.error)
    assert_raises(Sandbox::Error) { Sandbox.check! }
  end
end
