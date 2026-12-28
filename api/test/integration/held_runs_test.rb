require "test_helper"

# Runs held for someone's OK (see HeldRun), from the runner to the review.
class HeldRunsTest < ActionDispatch::IntegrationTest
  setup do
    @tmp = Dir.mktmpdir("pulse-held-test")
    @url = create_remote(@tmp)
    @headers = auth(register["token"])
    @user = User.find_by!(email: "ana@example.com")
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
    @dev = sh(@url, "rev-parse", "dev")
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  test "a run that changes a protected file is held, then approved" do
    task = @project.tasks.create!(title: "Deploy", status: "in_progress")
    run = run_agent("write deploy.sh", task:)
    assert_held run, "it changes protected files: deploy.sh"
    assert task.reload.in_review?

    get "/api/agent_runs?open=true", headers: @headers
    assert_equal [ run.id ], response.parsed_body.map { |r| r["id"] }
    get "/api/agent_runs/#{run.id}/diff", headers: @headers
    assert_equal [ "deploy.sh" ], response.parsed_body["files"].map { |f| f["path"] }
    assert_nil response.parsed_body["url"]

    review run, "reviewed"
    assert_response :ok
    assert run.reload.reviewed?
    assert_equal run.commit_sha, sh(@url, "rev-parse", "dev")
    assert_equal @dev, sh(@url, "rev-parse", "dev~1")
    assert_no_branch run
    assert task.reload.done?
  end

  test "approving puts the changes on top of what got to dev since" do
    held = run_agent("write deploy.sh")
    other = run_agent("write other.txt")
    assert other.completed?, other.error

    review held, "reviewed"
    assert_response :ok
    assert_equal held.reload.commit_sha, sh(@url, "rev-parse", "dev")
    assert_equal other.commit_sha, sh(@url, "rev-parse", "dev~1")
    assert_equal "Pulse <pulse@test>", sh(@url, "log", "-1", "--format=%cn <%ce>", "dev")
    assert_equal 1, sh(@project.dir.to_s, "worktree", "list").lines.size
  end

  test "approving changes that conflict fails and leaves the run held" do
    held = run_agent("write deploy.sh")
    push_to_dev("deploy.sh", "someone else's\n")
    dev = sh(@url, "rev-parse", "dev")

    review held, "reviewed"
    assert_response :conflict
    assert_match(/conflict.*deploy\.sh/, response.parsed_body["error"])
    assert held.reload.held?
    assert_equal dev, sh(@url, "rev-parse", "dev")
    assert_equal 1, sh(@project.dir.to_s, "worktree", "list").lines.size
  end

  test "discarding drops the changes" do
    run = run_agent("write deploy.sh")
    review run, "rejected"
    assert_response :ok
    assert run.reload.rejected?
    assert_nil run.commit_sha
    assert_no_branch run
    assert_equal @dev, sh(@url, "rev-parse", "dev")

    review run, "reviewed"
    assert_response :conflict
  end

  test "too many files and secrets are held, without showing the secret" do
    assert_held run_agent("many 41"), "it changes 41 files (the limit is 40)"
    run = run_agent("leak")
    assert_held run, "it may contain secrets: an AWS access key in leak.txt"
  end

  test "a run stopped by a limit keeps its changes, held" do
    assert_held run_agent("turns"), "the agent was stopped: Reached max turns (150)"

    run = run_agent("stuck")
    assert run.failed?, "nothing to hold"
    assert_equal "the agent was stopped: Reached max turns (150)", run.error
  end

  test "the check command decides whether changes are pushed" do
    @project.update!(verify_command: "echo checking; touch left-behind; test -f out.txt")
    run = run_agent("write out.txt")
    assert run.completed?, run.error
    assert_includes run.result, "(passed) ---\nchecking"
    assert_equal "out.txt", sh(@url, "show", "--name-only", "--format=", "dev"), "nothing of the check's"

    run = run_agent("write two.txt", verify: "echo 1 test failed; exit 1")
    assert_held run, /\Athe project's check command failed: the check exited with exit status: 1/
    assert_match(/\Awrote two\.txt\n\n--- Pulse check: .* \(failed\) ---\n1 test failed/, run.result)
  end

  test "a follow-up continues with the held changes and replaces the run" do
    held = run_agent("write two.txt", verify: "echo 1 test failed; test -f fix.txt")
    assert_held held
    child = AgentRun.create!(user: @user, project: @project, prompt: "write fix.txt", parent_run: held, provider: "claude_code", status: "running")
    prompt = AgentRunner.resume_prompt(child, held: true)
    assert_includes prompt, "1 test failed"
    assert_includes prompt, "uncommitted"

    review held, "reviewed"
    assert_response :conflict, "a follow-up is working on it"

    AgentRunner.new(child).run
    assert child.reload.completed?, child.error
    assert_equal %w[fix.txt two.txt], sh(@url, "show", "--name-only", "--format=", "dev").lines.map(&:strip)
    assert held.reload.reviewed?
    assert_match(/continued in run ##{child.id}/, held.error)
    assert_no_branch held
  end

  test "continuing doesn't get protected changes past the check, and a failed one leaves the parent held" do
    held = run_agent("write deploy.sh")
    child = run_agent("fail", parent_run: held)
    assert child.failed?
    assert_held held.reload

    child = run_agent("write more.txt", parent_run: held)
    assert_held child, "it changes protected files: deploy.sh"
    assert held.reload.reviewed?
  end

  test "deleting a held run drops its branch" do
    run = run_agent("write deploy.sh")
    delete "/api/agent_runs/#{run.id}", headers: @headers
    assert_response :no_content
    assert_no_branch run
  end

  test "the check command is set on the project" do
    patch "/api/projects/#{@project.id}", params: { verify_command: "  npm test " }, headers: @headers, as: :json
    assert_response :ok
    assert_equal "npm test", response.parsed_body["verify_command"]
    patch "/api/projects/#{@project.id}", params: { verify_command: "" }, headers: @headers, as: :json
    assert_nil response.parsed_body["verify_command"]
  end

  private
    def run_agent(prompt, verify: nil, **attrs)
      @project.update!(verify_command: verify) if verify
      run = AgentRun.create!(user: @user, project: @project, prompt:, provider: "claude_code", status: "running", **attrs)
      AgentRunner.new(run).run
      run.reload
    end

    def review(run, status)
      post "/api/agent_runs/#{run.id}/review", params: { status: }, headers: @headers, as: :json
    end

    # Held, on its branch in the clone and nowhere else, with the clone clean.
    def assert_held(run, reason = nil)
      assert run.held?, "#{run.status}: #{run.error}"
      assert_operator reason, :===, run.held_reasons.first if reason
      dir = @project.dir.to_s
      assert_equal run.commit_sha, sh(dir, "rev-parse", HeldRun.branch(run))
      assert_empty sh(dir, "status", "--porcelain")
      assert_equal sh(@url, "rev-parse", "dev"), sh(dir, "rev-parse", "HEAD")
      assert_equal %w[dev main], sh(@url, "branch", "--format=%(refname:short)").lines.map(&:strip)
    end

    def assert_no_branch(run)
      assert_empty sh(@project.dir.to_s, "branch", "--list", HeldRun.branch(run))
    end

    def push_to_dev(file, text)
      other = File.join(@tmp, "other")
      sh(@tmp, "clone", "-q", "-b", "dev", @url, other)
      File.write(File.join(other, file), text)
      sh(other, "add", ".")
      sh(other, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "other")
      sh(other, "push", "-q", "origin", "dev")
    end
end
