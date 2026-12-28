require "test_helper"

class ProjectPreparationTest < ActionDispatch::IntegrationTest
  setup do
    @tmp = Dir.mktmpdir("pulse-prepare-test")
    @url = create_remote(@tmp)
    @headers = auth(register["token"])
    @user = User.find_by!(email: "ana@example.com")
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
    # What the commands leave behind, outside the clone.
    @log = File.join(@tmp, "log")
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  test "proposes, runs the steps in order and keeps tests that pass as the check" do
    get "/api/projects/#{@project.id}/preparation", headers: @headers
    assert_equal [ nil, false, nil ], response.parsed_body.values_at("run", "prepared", "test_command")

    run = prepare(languages_command: "echo lang >> #{@log}", dependencies_command: "echo deps >> #{@log}; touch left",
      test_command: "echo ok")
    assert run.completed?, run.error
    assert_equal [ %w[languages completed], %w[dependencies completed], %w[tests completed] ], run.steps.map { |s| s.values_at("name", "status") }
    assert_equal "ok\n", run.steps.last["output"]
    assert_equal "lang\ndeps\n", File.read(@log)
    assert_equal "echo ok", @project.reload.verify_command
    assert_empty sh(@project.dir.to_s, "status", "--porcelain")

    get "/api/projects/#{@project.id}/preparation", headers: @headers
    assert_equal [ true, "echo ok" ], response.parsed_body.values_at("prepared", "test_command")
    assert_equal run.id, response.parsed_body["run"]["id"]
    assert_includes AgentRunner.build_prompt(AgentRun.new(project: @project, prompt: "x"), ""), "before pushing them: echo ok"
    get "/api/agent_runs?open=true", headers: @headers
    assert_empty response.parsed_body
  end

  test "a failing step stops it, and failing tests don't become the check" do
    run = prepare(dependencies_command: "echo no network; exit 7", test_command: "true")
    assert run.failed?
    assert_match(/dependencies exited with exit status: 7/, run.error)
    assert_equal [ [ "failed", "no network\n" ], [ "queued", nil ] ], run.steps.map { |s| s.values_at("status", "output") }
    assert_nil @project.reload.setup_fingerprint

    run = prepare(dependencies_command: "true", test_command: "echo 1 failed; exit 1")
    assert run.failed?
    assert @project.reload.setup_fingerprint, "installed all the same"
    assert_nil @project.verify_command
    get "/api/projects/#{@project.id}/preparation", headers: @headers
    assert_equal "echo 1 failed; exit 1", response.parsed_body["test_command"], "to fix and try again"
  end

  test "installs again only when the lockfiles change, before the check" do
    prepare(dependencies_command: "echo deps >> #{@log}", test_command: "test $(wc -l < #{@log}) -eq 2")
    @project.update!(verify_command: "test $(wc -l < #{@log}) -eq 2")
    run = run_agent("write out.txt")
    assert run.held?, "nothing changed, so it isn't installed again"
    HeldRun.discard(run)

    run = run_agent("write Gemfile.lock")
    assert run.completed?, "#{run.error} #{run.held_reasons}"
    assert_equal "deps\ndeps\n", File.read(@log)
  end

  test "an agent's change that can't be installed is held, and doesn't stop later runs" do
    prepare(dependencies_command: "test ! -f Gemfile.lock || { echo bad gem; exit 5; }", test_command: "true")
    run = run_agent("write Gemfile.lock")
    assert run.held?, run.error
    assert_match(/\Ainstalling its dependencies failed: .*exit status: 5: bad gem\z/, run.held_reasons.sole)
    assert run_agent("write out.txt").completed?
  end

  test "who can prepare, and when" do
    member = register(email: "bob@example.com")
    join("bob@example.com", @project.organization)
    @project.members.create!(user: User.find_by!(email: "bob@example.com"), permission: "developer")
    get "/api/projects/#{@project.id}/preparation", headers: auth(member["token"])
    assert_response :ok
    request_preparation({ test_command: "true" }, auth(member["token"]))
    assert_response :forbidden

    request_preparation({ test_command: " " })
    assert_response :bad_request
    request_preparation({ test_command: "true", databases: %w[oracle] })
    assert_response :bad_request
    request_preparation({ test_command: "true" })
    assert_response :created
    request_preparation({ test_command: "true" })
    assert_response :conflict
  end

  private
    def request_preparation(params, headers = @headers)
      post "/api/projects/#{@project.id}/preparation", params:, headers:, as: :json
    end

    def prepare(**params)
      request_preparation(params)
      assert_response :created, response.body
      execute(AgentRun.find(response.parsed_body["run"]["id"]))
    end

    def run_agent(prompt)
      execute(AgentRun.create!(user: @user, project: @project, prompt:, provider: "claude_code"))
    end

    # The way the dispatcher does.
    def execute(run)
      run = AgentRun.find(run.id)
      run.update!(status: "running", started_at: Time.current)
      AgentRunner.new(run).run
      run.reload
    end
end
