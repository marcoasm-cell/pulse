require "test_helper"

class RunDiffTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @user.settings.update!(token: "sk-ant-api-123")
    @tmp = Dir.mktmpdir("pulse-run-diff-test")
    @project = Project.create!(user: @user, name: "Repo", repo_url: create_remote(@tmp), repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def run_task(prompt)
    run = AgentRun.create!(user: @user, project: @project, prompt:, provider: "claude_code", status: "running")
    AgentRunner.new(run).run
    run.reload
  end

  test "shows what a run changed" do
    run = run_task("write out.txt")
    get "/api/agent_runs/#{run.id}/diff", headers: auth(@token)
    assert_response :ok
    body = response.parsed_body
    assert_equal [ run.commit_sha, nil, 1, 0 ], body.values_at("commit_sha", "url", "additions", "deletions")
    file = body["files"].sole
    assert_equal [ "out.txt", nil, "added", 1, 0, false, false ],
      file.values_at("path", "old_path", "status", "additions", "deletions", "binary", "too_large")
    assert_match(/^\+token=sk-ant-api-123\n\z/, file["patch"])

    # The project's site links to the commit when it's known.
    @project.update_column(:repo_url, "git@github.com:acme/app.git")
    get "/api/agent_runs/#{run.id}/diff", headers: auth(@token)
    assert_equal "https://github.com/acme/app/commit/#{run.commit_sha}", response.parsed_body["url"]
  end

  test "runs without a commit, and other people's runs, have no diff" do
    run = run_task("look around")
    get "/api/agent_runs/#{run.id}/diff", headers: auth(@token)
    assert_response :not_found
    assert_equal({ "error" => "run made no commit" }, response.parsed_body)

    other = register(email: "bruno@example.com")["token"]
    run = run_task("write out.txt")
    get "/api/agent_runs/#{run.id}/diff", headers: auth(other)
    assert_response :not_found

    @project.update_column(:status, "cloning")
    get "/api/agent_runs/#{run.id}/diff", headers: auth(@token)
    assert_response :conflict
  end
end
