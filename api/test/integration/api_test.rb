require "test_helper"

class ApiTest < ActionDispatch::IntegrationTest
  test "register, login and profile" do
    body = register
    assert body["token"].present?
    assert_equal "ana@example.com", body["user"]["email"]
    assert_not body["user"].key?("password_hash")

    post "/api/auth/register", params: { email: "ANA@example.com", name: "A", password: "password123" }, as: :json
    assert_response :conflict
    assert_equal({ "error" => "email already registered" }, response.parsed_body)

    post "/api/auth/login", params: { email: "ana@example.com", password: "wrong-password" }, as: :json
    assert_response :unauthorized
    post "/api/auth/login", params: { email: " Ana@Example.com ", password: "password123" }, as: :json
    assert_response :ok
    token = response.parsed_body["token"]

    get "/api/me"
    assert_response :unauthorized
    patch "/api/me", params: { name: "Ana B", current_password: "nope", new_password: "newpassword" }, headers: auth(token), as: :json
    assert_response :bad_request
    patch "/api/me", params: { name: "Ana B", current_password: "password123", new_password: "newpassword" }, headers: auth(token), as: :json
    assert_response :ok
    assert_equal "Ana B", response.parsed_body["name"]
    assert User.find_by(email: "ana@example.com").password_matches?("newpassword")
  end

  test "settings never return tokens" do
    token = register["token"]
    get "/api/me/settings", headers: auth(token)
    assert_equal "claude_code", response.parsed_body["provider"]
    assert_equal false, response.parsed_body["has_token"]

    put "/api/me/settings", params: { provider: "gemini", model: "gemini-pro", token: " g-key ", git_token: "ghp" }, headers: auth(token), as: :json
    assert_response :ok
    body = response.parsed_body
    assert_equal [ "gemini", "gemini-pro", true, true ], body.values_at("provider", "model", "has_token", "has_git_token")
    assert_not body.key?("token")
    assert_equal "g-key", User.last.settings.token

    put "/api/me/settings", params: { clear_token: true, model: "" }, headers: auth(token), as: :json
    assert_equal [ nil, false, true ], response.parsed_body.values_at("model", "has_token", "has_git_token")

    put "/api/me/settings", params: { provider: "nope" }, headers: auth(token), as: :json
    assert_response :bad_request
  end

  test "tasks" do
    token = register["token"]
    user = User.last
    user.settings.update!(provider: "gemini", model: "gemini-pro")
    project = Project.create!(user:, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo", status: "ready")

    post "/api/tasks", params: { project_id: project.id, prompt: "  " }, headers: auth(token), as: :json
    assert_response :bad_request
    post "/api/tasks", params: { project_id: project.id + 1, prompt: "x" }, headers: auth(token), as: :json
    assert_equal({ "error" => "project not found" }, response.parsed_body)

    post "/api/tasks", params: { project_id: project.id, prompt: " Add login " }, headers: auth(token), as: :json
    assert_response :created
    task = response.parsed_body
    assert_equal [ "queued", "Add login", "gemini", "gemini-pro" ], task.values_at("status", "prompt", "provider", "model")

    post "/api/tasks", params: { project_id: project.id, prompt: "follow up", parent_task_id: task["id"], provider: "claude_code" }, headers: auth(token), as: :json
    assert_response :created
    assert_equal [ task["id"], "claude_code", nil ], response.parsed_body.values_at("parent_task_id", "provider", "model")

    get "/api/tasks", params: { project_id: project.id, status: "queued", limit: 1 }, headers: auth(token)
    assert_equal 1, response.parsed_body.size

    patch "/api/tasks/#{task["id"]}", params: { prompt: "Add logout" }, headers: auth(token), as: :json
    assert_equal "Add logout", response.parsed_body["prompt"]

    post "/api/tasks/#{task["id"]}/cancel", headers: auth(token)
    assert_response :ok
    assert_equal "cancelled", response.parsed_body["status"]
    post "/api/tasks/#{task["id"]}/cancel", headers: auth(token)
    assert_equal({ "error" => "task is already cancelled" }, response.parsed_body)
    patch "/api/tasks/#{task["id"]}", params: { prompt: "x" }, headers: auth(token), as: :json
    assert_response :conflict

    post "/api/tasks/#{task["id"]}/review", params: { status: "reviewed" }, headers: auth(token), as: :json
    assert_response :conflict
    Task.find(task["id"]).update!(status: "completed")
    post "/api/tasks/#{task["id"]}/review", params: { status: "nope" }, headers: auth(token), as: :json
    assert_response :bad_request
    post "/api/tasks/#{task["id"]}/review", params: { status: "rejected" }, headers: auth(token), as: :json
    assert_equal "rejected", response.parsed_body["status"]
    get "/api/tasks", params: { exclude_status: "reviewed,rejected" }, headers: auth(token)
    assert_equal [ "queued" ], response.parsed_body.pluck("status")

    Task.find(task["id"]).update!(status: "running")
    delete "/api/tasks/#{task["id"]}", headers: auth(token)
    assert_response :conflict
    delete "/api/projects/#{project.id}", headers: auth(token)
    assert_response :conflict
    Task.find(task["id"]).update!(status: "failed")
    delete "/api/tasks/#{task["id"]}", headers: auth(token)
    assert_response :no_content
    delete "/api/projects/#{project.id}", headers: auth(token)
    assert_response :no_content
    assert_equal 0, Task.count
  end

  test "projects can be renamed" do
    token = register["token"]
    project = Project.create!(user: User.last, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")
    patch "/api/projects/#{project.id}", params: { name: " " }, headers: auth(token), as: :json
    assert_response :bad_request
    patch "/api/projects/#{project.id}", params: { name: " Website " }, headers: auth(token), as: :json
    assert_equal "Website", response.parsed_body["name"]
  end

  test "admins manage users" do
    admin = register["token"]
    assert User.last.admin?
    member = register(email: "bo@example.com")["token"]
    assert_not User.last.admin?

    get "/api/users", headers: auth(member)
    assert_response :forbidden
    get "/api/users", headers: auth(admin)
    assert_equal [ "ana@example.com", "bo@example.com" ], response.parsed_body.pluck("email").sort
    assert_not response.parsed_body.first.key?("password_hash")
    post "/api/users", params: { email: "cy@example.com", name: "Cy", password: "password123" }, headers: auth(member), as: :json
    assert_response :forbidden

    post "/api/users", params: { email: "Cy@example.com", name: "Cy", password: "short" }, headers: auth(admin), as: :json
    assert_response :bad_request
    post "/api/users", params: { email: "Cy@example.com", name: "Cy", password: "password123", admin: true }, headers: auth(admin), as: :json
    assert_response :created
    cy = response.parsed_body
    assert_equal [ "cy@example.com", true ], cy.values_at("email", "admin")
    assert User.find(cy["id"]).settings

    patch "/api/users/#{cy["id"]}", params: { email: "bo@example.com" }, headers: auth(admin), as: :json
    assert_response :conflict
    patch "/api/users/#{cy["id"]}", params: { name: "Cyril", password: "newpassword", admin: false }, headers: auth(admin), as: :json
    assert_equal [ "Cyril", false ], response.parsed_body.values_at("name", "admin")
    assert User.find(cy["id"]).password_matches?("newpassword")
    patch "/api/users/#{User.find_by(email: "ana@example.com").id}", params: { admin: false }, headers: auth(admin), as: :json
    assert_response :bad_request
  end

  test "users only see their own projects and tasks" do
    other = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    project = Project.create!(user: other, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")
    task = Task.create!(user: other, project:, prompt: "x", provider: "claude_code")
    token = register["token"]

    get "/api/projects/#{project.id}", headers: auth(token)
    assert_response :not_found
    get "/api/tasks/#{task.id}", headers: auth(token)
    assert_response :not_found
    get "/api/projects", headers: auth(token)
    assert_equal [], response.parsed_body
  end

  test "admins see every project and assign users to them" do
    admin = register["token"]
    owner = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    project = Project.create!(user: owner, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo", status: "ready")
    task = Task.create!(user: owner, project:, prompt: "x", provider: "claude_code")
    member = register(email: "cy@example.com")["token"]
    cy = User.last

    get "/api/projects", headers: auth(admin)
    assert_equal [ project.id ], response.parsed_body.pluck("id")
    get "/api/tasks/#{task.id}", headers: auth(admin)
    assert_response :ok
    get "/api/projects/#{project.id}", headers: auth(member)
    assert_response :not_found

    put "/api/projects/#{project.id}/members/#{cy.id}", headers: auth(member), as: :json
    assert_response :forbidden
    put "/api/projects/#{project.id}/members/#{cy.id}", params: { permission: "nope" }, headers: auth(admin), as: :json
    assert_response :bad_request
    put "/api/projects/#{project.id}/members/#{cy.id}", headers: auth(admin), as: :json
    assert_equal [ "developer", "cy@example.com" ], [ response.parsed_body["permission"], response.parsed_body.dig("user", "email") ]

    get "/api/projects", headers: auth(member)
    assert_equal [ project.id ], response.parsed_body.pluck("id")
    get "/api/projects/#{project.id}/members", headers: auth(member)
    assert_equal [ cy.id ], response.parsed_body.pluck("user_id")
    get "/api/tasks", headers: auth(member)
    assert_equal [ task.id ], response.parsed_body.pluck("id")
    post "/api/tasks", params: { project_id: project.id, prompt: "y" }, headers: auth(member), as: :json
    assert_response :created
    patch "/api/projects/#{project.id}", params: { name: "Mine" }, headers: auth(member), as: :json
    assert_response :forbidden
    patch "/api/projects/#{project.id}", params: { name: "Renamed" }, headers: auth(admin), as: :json
    assert_response :ok

    delete "/api/projects/#{project.id}/members/#{cy.id}", headers: auth(admin)
    assert_response :no_content
    get "/api/projects", headers: auth(member)
    assert_equal [], response.parsed_body
  end

  test "project creation validates the repository" do
    token = register["token"]
    post "/api/projects", params: { name: "x", repo_url: "file:///tmp/x" }, headers: auth(token), as: :json
    assert_response :bad_request
    Project.create!(user: User.last, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")
    post "/api/projects", params: { name: "x", repo_url: "https://example.com/other/repo.git" }, headers: auth(token), as: :json
    assert_response :conflict
    assert_equal "folder 'repo' is already used by another project", response.parsed_body["error"]
  end

  test "dispatcher claims one task per ready project" do
    user = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    ready = Project.create!(user:, name: "A", repo_url: "git@host:a.git", repo_name: "a", status: "ready")
    cloning = Project.create!(user:, name: "B", repo_url: "git@host:b.git", repo_name: "b")
    first = Task.create!(user:, project: ready, prompt: "1", provider: "claude_code")
    Task.create!(user:, project: ready, prompt: "2", provider: "claude_code")
    Task.create!(user:, project: cloning, prompt: "3", provider: "claude_code")

    assert_equal [ first.id ], Task.claim_next(10).map(&:id)
    assert_empty Task.claim_next(10)
    assert_equal 1, Task.fail_orphaned
  end

  test "health and unknown api paths" do
    get "/healthz"
    assert_equal "ok", response.parsed_body["status"]
    get "/api/nope"
    assert_response :not_found
    assert_equal({ "error" => "not found" }, response.parsed_body)
  end
end
