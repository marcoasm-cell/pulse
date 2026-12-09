require "test_helper"

class AgentRunnerTest < ActiveSupport::TestCase
  setup do
    @tmp = Dir.mktmpdir("pulse-runner-test")
    @url = create_remote(@tmp)
    @user = User.register!(email: "ana@example.com", name: "Ana", password: "password123")
    @user.settings.update!(token: "sk-ant-api-123")
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  test "clones dev" do
    assert_equal "dev", @project.branch
    assert File.exist?(@project.dir.join("README.md"))
  end

  test "creates dev from main when the repository has no dev, and runs on it" do
    sh(@url, "branch", "-D", "dev")
    main = sh(@url, "rev-parse", "main")
    project = Project.create!(user: @user, name: "No dev", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(project).run

    assert project.reload.ready?, project.error
    assert_equal "dev", project.branch
    assert_equal main, sh(@url, "rev-parse", "dev"), "dev pushed, starting at main"
    assert_equal "dev", sh(project.dir.to_s, "rev-parse", "--abbrev-ref", "HEAD")

    run = AgentRun.create!(user: @user, project:, prompt: "write out.txt", provider: "claude_code")
    AgentRunner.new(run).run
    assert run.reload.completed?, run.error
    assert_equal sh(@url, "rev-parse", "dev"), run.commit_sha
    assert_equal main, sh(@url, "rev-parse", "main"), "main untouched"
  ensure
    FileUtils.rm_rf(project.dir) if project
  end

  test "a project left on main gets dev created from main and runs commit there" do
    sh(@url, "branch", "-D", "dev")
    main = sh(@url, "rev-parse", "main")
    @project.update!(branch: "main")
    sh(@project.dir.to_s, "checkout", "-q", "-B", "main", "origin/main")

    run = run_task("write out.txt")
    assert run.completed?, run.error
    assert_equal sh(@url, "rev-parse", "dev"), run.commit_sha
    assert_equal main, sh(@url, "rev-parse", "dev~1"), "dev starts at main"
    assert_equal main, sh(@url, "rev-parse", "main"), "main untouched"
    assert_equal "dev", @project.reload.branch

    second = run_task("write two.txt")
    assert second.completed?, second.error
    assert_equal sh(@url, "rev-parse", "dev"), second.commit_sha
    assert_equal main, sh(@url, "rev-parse", "main"), "main still untouched"
  end

  test "runs push to the project's repository even if the clone's origin points elsewhere" do
    other = create_remote(File.join(@tmp, "other"))
    sh(@project.dir.to_s, "remote", "set-url", "origin", other)
    other_dev = sh(other, "rev-parse", "dev")

    run = run_task("write out.txt")
    assert run.completed?, run.error
    assert_equal @url, sh(@project.dir.to_s, "remote", "get-url", "origin")
    assert_equal sh(@url, "rev-parse", "dev"), run.commit_sha
    assert_equal other_dev, sh(other, "rev-parse", "dev"), "the other repository is untouched"
  end

  test "a repository with neither dev nor main fails to clone" do
    sh(@url, "branch", "-m", "main", "trunk")
    sh(@url, "branch", "-D", "dev")
    project = Project.create!(user: @user, name: "Neither", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(project).run

    assert project.reload.failed?
    assert_equal "repository has neither a 'dev' nor a 'main' branch", project.error
    assert_not File.exist?(project.dir)
  end

  test "commits and pushes the provider's changes" do
    run = run_task("write out.txt\nmore detail")
    assert run.completed?, run.error
    assert_equal "wrote out.txt\n", run.result
    assert_equal sh(@url, "rev-parse", "dev"), run.commit_sha
    assert_equal "feature: write out.txt", sh(@url, "log", "-1", "--format=%s", "dev")
    assert_equal "token=sk-ant-api-123", sh(@url, "show", "dev:out.txt")
    assert_nil run.process_id
  end

  test "completes without a commit when nothing changed" do
    run = run_task("look around")
    assert run.completed?
    assert_nil run.commit_sha
  end

  test "records a failing provider" do
    run = run_task("fail")
    assert run.failed?
    assert_equal "partial output\n", run.result
    assert_match(/exited with exit status: 3: boom/, run.error)
    assert_reverted "failed.txt"
  end

  test "a provider that fails without a word on stderr is explained by its output" do
    run = run_task("quiet-fail")
    assert run.failed?
    assert_equal "claude exited with exit status: 1: Invalid API key · Please run /login", run.error.sub(/\A\S*fake_provider/, "claude")
  end

  test "commits are authored by the git token's owner and committed by Pulse" do
    run = run_task("write out.txt")
    assert_equal "Pulse <pulse@test>|Pulse <pulse@test>", sh(@url, "log", "-1", "--format=%an <%ae>|%cn <%ce>", run.commit_sha)

    git_host = GitHost.create!(user: @user, source: "github", name: "gh", token: "t", account: "ana",
      author_name: "Ana Silva", author_email: "42+ana@users.noreply.github.com")
    @project.update_column(:git_host_id, git_host.id) # a local repository, not on github.com
    run = run_task("write two.txt")
    assert run.completed?, run.error
    assert_equal "Ana Silva <42+ana@users.noreply.github.com>|Pulse <pulse@test>",
      sh(@url, "log", "-1", "--format=%an <%ae>|%cn <%ce>", run.commit_sha)
  end

  test "a run whose push fails leaves no commit behind" do
    head = sh(@url, "rev-parse", "dev")
    File.write(File.join(@url, "hooks", "pre-receive"), "#!/bin/sh\necho rejected >&2\nexit 1\n")
    FileUtils.chmod("+x", File.join(@url, "hooks", "pre-receive"))
    run = run_task("write blocked.txt")
    assert run.failed?
    assert_match(/rejected/, run.error)
    assert_reverted "blocked.txt"
    assert_equal head, sh(@project.dir.to_s, "rev-parse", "HEAD"), "the unpushed commit is gone"
    assert_equal head, sh(@url, "rev-parse", "dev")
  end

  test "cancels a running provider" do
    run = AgentRun.create!(user: @user, project: @project, prompt: "sleep", provider: "claude_code", status: "running")
    thread = AgentRunner.start(run)
    sleep 0.1 until Pulse.running[run.id] && run.reload.process_id
    Pulse.running[run.id].set
    thread.join(10)
    assert run.reload.cancelled?
    assert_reverted "sleeping.txt"
  end

  test "follow-up prompts include the chain of earlier runs, oldest first" do
    first = AgentRun.create!(user: @user, project: @project, prompt: "build it", provider: "gemini",
      status: "completed", commit_sha: "abc123", result: "built")
    parent = AgentRun.create!(user: @user, project: @project, prompt: "fix it", provider: "gemini",
      status: "failed", error: "boom", result: "out", parent_run: first)
    child = AgentRun.new(id: 99, prompt: "try again", parent_run: parent, provider: "gemini")
    prompt = AgentRunner.task_prompt(child)
    assert_operator prompt.index("## Run ##{first.id}"), :<, prompt.index("## Run ##{parent.id}")
    assert_includes prompt, "### Commit\nabc123\n"
    assert_includes prompt, "### Error\nboom\n"
    assert prompt.end_with?("## New instructions\ntry again")
  end

  test "runs record a session and follow-ups resume it" do
    parent = run_task("write a.txt")
    assert parent.completed?, parent.error
    assert_match(/\A\h{8}-/, parent.session_id)

    child = run_task("write b.txt", parent_run: parent)
    assert child.completed?, child.error
    assert_not_equal parent.session_id, child.session_id
    assert child.result.start_with?("resumed #{parent.session_id}\n"), child.result
    assert_equal "token=sk-ant-api-123", sh(@url, "show", "dev:b.txt")
  end

  test "follow-ups start a new session with the earlier runs as text when the old one is gone" do
    parent = run_task("look around")
    FileUtils.rm_rf(@project.dir.join(".git", "fake-sessions"))

    child = run_task("write c.txt", parent_run: parent)
    assert child.completed?, child.error
    assert_equal "wrote c.txt\n", child.result
    assert_includes File.read(@project.dir.join(".git", "fake-sessions", child.session_id)), "write c.txt"
  end

  test "follow-ups of another provider don't resume the session" do
    parent = AgentRun.create!(user: @user, project: @project, prompt: "x", provider: "claude_code",
      status: "completed", session_id: SecureRandom.uuid)
    assert_equal parent.session_id, AgentRunner.resumable_session(AgentRun.new(parent_run: parent, provider: "claude_code"))
    assert_nil AgentRunner.resumable_session(AgentRun.new(parent_run: parent, provider: "gemini"))
  end

  test "prompts start with the agent instructions" do
    run = AgentRun.new(prompt: "add a test")
    assert_equal "Be brief.\n\nadd a test", AgentRunner.build_prompt(run, "Be brief.")
    assert_equal "add a test", AgentRunner.build_prompt(run, "")
  end

  test "attached images are given to the agent as files outside the clone, and removed afterwards" do
    png = "\x89PNG\r\n\x1a\nfake".b
    run = AgentRun.create!(user: @user, project: @project, prompt: "copy-image copy.png", provider: "claude_code",
      status: "running", image_count: 2)
    run.images.create!(position: 0, content_type: "image/png", data: png)
    run.images.create!(position: 1, content_type: "image/jpeg", data: "jpeg".b)
    dir = AgentRunner.images_dir(run)
    assert_includes AgentRunner.build_prompt(run, ""), "2 images to these instructions; look at them (read the files)"
    assert_equal [ "#{dir}/image-1.png", "#{dir}/image-2.jpg" ], AgentRunner.image_paths(run)

    AgentRunner.new(run).run
    assert run.reload.completed?, run.error
    assert_equal png, File.binread(@project.dir.join("copy.png"))
    assert_equal "copy.png", sh(@project.dir.to_s, "show", "--name-only", "--format=", run.commit_sha), "only what the agent wrote"
    assert_not dir.exist?
  end

  test "commit message uses the first non-empty line" do
    assert_equal "feature: Add login page\n\nPulse run #42",
      AgentRunner.commit_message(AgentRun.new(id: 42, prompt: "\n  Add login page  \nmore detail"))
    assert AgentRunner.commit_message(AgentRun.new(id: 1, prompt: "a" * 100)).start_with?("feature: #{"a" * 60}...")
  end

  test "tail keeps the end of long output" do
    t = AgentRunner.tail("é" * AgentRunner::MAX_RESULT_BYTES + "END")
    assert t.start_with?("[output truncated]\n")
    assert t.end_with?("END")
    assert t.valid_encoding?
    assert_equal "short", AgentRunner.tail("short")
  end

  private
    def run_task(prompt, parent_run: nil)
      run = AgentRun.create!(user: @user, project: @project, prompt:, parent_run:, provider: "claude_code", status: "running")
      AgentRunner.new(run).run
      run.reload
    end

    # The clone is back to the remote's dev, without the run's file.
    def assert_reverted(file)
      dir = @project.dir.to_s
      assert_not File.exist?(File.join(dir, file)), "#{file} was reverted"
      assert_empty sh(dir, "status", "--porcelain")
    end
end
