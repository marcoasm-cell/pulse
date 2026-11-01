require "test_helper"

class TaskRunnerTest < ActiveSupport::TestCase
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

  test "commits and pushes the provider's changes" do
    task = run_task("write out.txt\nmore detail")
    assert task.completed?, task.error
    assert_equal "wrote out.txt\n", task.result
    assert_equal sh(@url, "rev-parse", "dev"), task.commit_sha
    assert_equal "feature: write out.txt", sh(@url, "log", "-1", "--format=%s", "dev")
    assert_equal "token=sk-ant-api-123", sh(@url, "show", "dev:out.txt")
    assert_nil task.process_id
  end

  test "completes without a commit when nothing changed" do
    task = run_task("look around")
    assert task.completed?
    assert_nil task.commit_sha
  end

  test "records a failing provider" do
    task = run_task("fail")
    assert task.failed?
    assert_equal "partial output\n", task.result
    assert_match(/exited with exit status: 3: boom/, task.error)
  end

  test "cancels a running provider" do
    task = Task.create!(user: @user, project: @project, prompt: "sleep", provider: "claude_code", status: "running")
    thread = TaskRunner.start(task)
    sleep 0.1 until Pulse.running[task.id] && task.reload.process_id
    Pulse.running[task.id].set
    thread.join(10)
    assert task.reload.cancelled?
  end

  test "follow-up prompts include the parent task" do
    parent = Task.create!(user: @user, project: @project, prompt: "fix it", provider: "claude_code",
      status: "failed", error: "boom", result: "out")
    child = Task.new(id: 2, prompt: "try again", parent_task: parent)
    prompt = TaskRunner.build_prompt(child)
    assert_includes prompt, "previous task (##{parent.id})"
    assert_includes prompt, "## Previous task error\nboom\n"
    assert prompt.end_with?("## New instructions\ntry again")
  end

  test "commit message uses the first non-empty line" do
    assert_equal "feature: Add login page\n\nPulse task #42",
      TaskRunner.commit_message(Task.new(id: 42, prompt: "\n  Add login page  \nmore detail"))
    assert TaskRunner.commit_message(Task.new(id: 1, prompt: "a" * 100)).start_with?("feature: #{"a" * 60}...")
  end

  test "tail keeps the end of long output" do
    t = TaskRunner.tail("é" * TaskRunner::MAX_RESULT_BYTES + "END")
    assert t.start_with?("[output truncated]\n")
    assert t.end_with?("END")
    assert t.valid_encoding?
    assert_equal "short", TaskRunner.tail("short")
  end

  private
    def run_task(prompt)
      task = Task.create!(user: @user, project: @project, prompt:, provider: "claude_code", status: "running")
      TaskRunner.new(task).run
      task.reload
    end
end
