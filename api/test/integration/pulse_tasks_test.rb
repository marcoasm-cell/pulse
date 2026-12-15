require "test_helper"

class PulseTasksTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"] # first user: admin
    @admin = User.last
    @project = Project.create!(user: @admin, name: "Website", repo_url: "git@host:org/site.git", repo_name: "site", status: "ready")
  end

  def create_task(**params)
    post "/api/projects/#{@project.id}/tasks", params:, headers: auth(@token), as: :json
    response.parsed_body
  end

  # A member of the admin's organization, on none of its projects.
  def as_user(email)
    join(User.register!(email:, name: email.split("@").first.capitalize, password: "password123"))
    post "/api/auth/login", params: { email:, password: "password123" }, as: :json
    response.parsed_body["token"]
  end

  test "tasks are created, listed, edited and deleted" do
    assert_equal({ "error" => "Title can't be blank" }, create_task(title: "  "))
    assert_equal({ "error" => "status must be one of: todo, in_progress, in_review, done" }, create_task(title: "x", status: "nope"))

    task = create_task(title: " Add a contact form ", description: "Name, email and message.\n")
    assert_response :created
    assert_equal [ "Add a contact form", "Name, email and message.", "todo", @admin.id, nil ],
      task.values_at("title", "description", "status", "creator_id", "assignee_id")
    create_task(title: "Fix the footer", status: "done")

    get "/api/projects/#{@project.id}/tasks", headers: auth(@token)
    assert_equal [ "Add a contact form", "Fix the footer" ], response.parsed_body.map { |t| t["title"] }
    get "/api/projects/#{@project.id}/tasks", params: { status: "done" }, headers: auth(@token)
    assert_equal [ "Fix the footer" ], response.parsed_body.map { |t| t["title"] }

    patch "/api/tasks/#{task["id"]}", params: { status: "in_review", assignee_id: @admin.id }, headers: auth(@token), as: :json
    assert_equal [ "in_review", { "id" => @admin.id, "name" => "Ana", "email" => "ana@example.com" } ],
      response.parsed_body.values_at("status", "assignee")
    patch "/api/tasks/#{task["id"]}", params: { assignee_id: nil }, headers: auth(@token), as: :json
    assert_nil response.parsed_body["assignee"]

    delete "/api/tasks/#{task["id"]}", headers: auth(@token)
    assert_response :no_content
    get "/api/tasks/#{task["id"]}", headers: auth(@token)
    assert_response :not_found
  end

  test "only people who can see the project see its tasks or are assigned them" do
    task = create_task(title: "Secret")
    outsider = as_user("bo@example.com")
    bo = User.last

    get "/api/tasks/#{task["id"]}", headers: auth(outsider)
    assert_response :not_found
    post "/api/projects/#{@project.id}/tasks", params: { title: "x" }, headers: auth(outsider), as: :json
    assert_response :not_found
    get "/api/tasks", params: { source: "pulse" }, headers: auth(outsider)
    assert_empty response.parsed_body["tasks"]

    patch "/api/tasks/#{task["id"]}", params: { assignee_id: bo.id }, headers: auth(@token), as: :json
    assert_equal({ "error" => "Assignee can't see this project" }, response.parsed_body)

    # Members see and edit them, but only delete their own.
    ProjectMember.create!(project: @project, user: bo, permission: "developer")
    get "/api/projects/#{@project.id}/assignees", headers: auth(outsider)
    assert_equal [ [ @admin.id, "Ana" ], [ bo.id, "Bo" ] ], response.parsed_body.map { |u| u.values_at("id", "name") }
    patch "/api/tasks/#{task["id"]}", params: { assignee_id: bo.id }, headers: auth(@token), as: :json
    assert_response :ok
    patch "/api/tasks/#{task["id"]}", params: { title: "Less secret" }, headers: auth(outsider), as: :json
    assert_equal "Less secret", response.parsed_body["title"]
    delete "/api/tasks/#{task["id"]}", headers: auth(outsider)
    assert_response :forbidden
  end

  test "the tasks list has the open Pulse tasks next to the trackers' ones" do
    task = create_task(title: "Add a contact form")
    create_task(title: "Old", status: "done")

    get "/api/tasks", headers: auth(@token)
    assert_equal [ { "source" => "pulse", "id" => task["id"].to_s, "key" => "##{task["id"]}", "title" => "Add a contact form",
      "status" => "todo", "project" => "Website", "project_id" => @project.id.to_s, "url" => "/tasks/#{task["id"]}",
      "assignee" => nil } ], response.parsed_body["tasks"].map { |t| t.except("updated_at") }

    get "/api/tasks", params: { source: "jira" }, headers: auth(@token)
    assert_empty response.parsed_body["tasks"]
  end

  test "runs started from a task move it along" do
    task = create_task(title: "Add a contact form")
    other = Project.create!(user: @admin, name: "Other", repo_url: "git@host:org/other.git", repo_name: "other", status: "ready")
    post "/api/agent_runs", params: { project_id: other.id, prompt: "x", task_id: task["id"] }, headers: auth(@token), as: :json
    assert_equal({ "error" => "task not found in this project" }, response.parsed_body)

    post "/api/agent_runs", params: { project_id: @project.id, prompt: "Add the form", task_id: task["id"] }, headers: auth(@token), as: :json
    assert_response :created
    run = AgentRun.find(response.parsed_body["id"])
    assert_equal task["id"], response.parsed_body["task_id"]
    assert_equal "in_progress", Task.find(task["id"]).status

    get "/api/agent_runs", params: { task_id: task["id"] }, headers: auth(@token)
    assert_equal [ run.id ], response.parsed_body.map { |r| r["id"] }

    # A failed run leaves it in progress; a completed one sends it to review.
    run.update!(status: "running")
    run.finish!("failed", error: "boom")
    assert_equal "in_progress", Task.find(task["id"]).status
    run.update!(status: "running")
    run.finish!("completed", commit_sha: "abc")
    assert_equal "in_review", Task.find(task["id"]).status

    post "/api/agent_runs/#{run.id}/review", params: { status: "rejected" }, headers: auth(@token), as: :json
    assert_equal "todo", Task.find(task["id"]).status

    # Reviewing a run marks the task done.
    run.reload.update!(status: "completed") # it was rejected
    post "/api/agent_runs/#{run.id}/review", params: { status: "reviewed" }, headers: auth(@token), as: :json
    assert_equal "done", Task.find(task["id"]).status

    # A status set by hand isn't overridden by later runs, and deleting the task keeps its runs.
    patch "/api/tasks/#{task["id"]}", params: { status: "in_review" }, headers: auth(@token), as: :json
    post "/api/agent_runs", params: { project_id: @project.id, prompt: "again", task_id: task["id"] }, headers: auth(@token), as: :json
    assert_equal "in_review", Task.find(task["id"]).status
    delete "/api/tasks/#{task["id"]}", headers: auth(@token)
    assert_nil run.reload.task_id
  end

  test "deleting a project deletes its tasks" do
    create_task(title: "x")
    delete "/api/projects/#{@project.id}", headers: auth(@token)
    assert_response :no_content
    assert_equal 0, Task.count
  end
end
