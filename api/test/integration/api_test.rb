require "test_helper"

class ApiTest < ActionDispatch::IntegrationTest
  # Answers `"GET host/path" => [status, body]` and records the requests.
  class FakeTransport
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def call(method, uri, headers, _body)
      @requests << { uri:, headers: }
      status, data = @responses.fetch("#{method.upcase} #{uri.host}#{uri.path}") { [ 404, {} ] }
      [ status, data.to_json ]
    end
  end

  test "register, login and profile" do
    body = register
    assert body["token"].present?
    assert_equal "ana@example.com", body["user"]["email"]
    assert_not body["user"].key?("password_hash")
    # In an organization of their own, as its admin.
    org = Organization.last
    assert_equal [ true, { "id" => org.id, "name" => "Ana", "role" => "admin", "logo_updated_at" => nil } ], body["user"].values_at("admin", "organization")
    assert_equal [ body["user"]["organization"] ], body["user"]["organizations"]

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

    put "/api/me/settings", params: { provider: "gemini", model: "gemini-pro", token: " g-key " }, headers: auth(token), as: :json
    assert_response :ok
    body = response.parsed_body
    assert_equal [ "gemini", "gemini-pro", true ], body.values_at("provider", "model", "has_token")
    assert_not body.key?("token")
    assert_equal "g-key", User.last.settings.token

    put "/api/me/settings", params: { clear_token: true, model: "" }, headers: auth(token), as: :json
    assert_equal [ nil, false ], response.parsed_body.values_at("model", "has_token")

    put "/api/me/settings", params: { provider: "nope" }, headers: auth(token), as: :json
    assert_response :bad_request
  end

  test "models come from the settings, or a default list" do
    token = register["token"]
    get "/api/me/models", headers: auth(token)
    assert_response :ok
    assert_equal ProviderModels::DEFAULTS["claude_code"].map { |m| m[:id] }, response.parsed_body.map { |m| m["id"] }
    get "/api/me/models", params: { provider: "gemini" }, headers: auth(token)
    assert_equal ProviderModels::DEFAULTS["gemini"].map { |m| m[:id] }, response.parsed_body.map { |m| m["id"] }
    get "/api/me/models", params: { provider: "nope" }, headers: auth(token)
    assert_response :bad_request
    get "/api/me/settings", headers: auth(token)
    assert_equal ProviderModels::DEFAULTS["gemini"].size, response.parsed_body["models"]["gemini"].size

    # A provider's list is replaced; blank ids are dropped and a missing name is the id.
    put "/api/me/settings", params: { models: { gemini: [
      { id: " gemini-x ", name: "Gemini X" }, { id: "gemini-y" }, { id: " ", name: "Blank" }
    ] } }, headers: auth(token), as: :json
    assert_response :ok
    expected = [ { "id" => "gemini-x", "name" => "Gemini X" }, { "id" => "gemini-y", "name" => "gemini-y" } ]
    assert_equal expected, response.parsed_body["models"]["gemini"]
    assert_equal ProviderModels::DEFAULTS["claude_code"].size, response.parsed_body["models"]["claude_code"].size
    get "/api/me/models", params: { provider: "gemini" }, headers: auth(token)
    assert_equal expected, response.parsed_body
    # The token isn't involved, whatever the provider.
    User.last.settings.update!(token: "sk-ant-api-key")
    get "/api/me/models", params: { provider: "gemini" }, headers: auth(token)
    assert_equal expected, response.parsed_body

    # An empty list stays empty; null goes back to the defaults.
    put "/api/me/settings", params: { models: { claude_code: [] } }, headers: auth(token), as: :json
    assert_equal [], response.parsed_body["models"]["claude_code"]
    put "/api/me/settings", params: { models: { claude_code: nil, gemini: nil } }, headers: auth(token), as: :json
    assert_equal ProviderModels::DEFAULTS["claude_code"].size, response.parsed_body["models"]["claude_code"].size
    assert_equal ProviderModels::DEFAULTS["gemini"].size, response.parsed_body["models"]["gemini"].size

    [
      { models: "x" },
      { models: { gemini: "x" } },
      { models: { gemini: [ "x" ] } },
      { models: { nope: [ { id: "a" } ] } },
      { models: { gemini: [ { id: "a" }, { id: "a" } ] } },
      { models: { gemini: [ { id: "a" * 201 } ] } }
    ].each do |body|
      put "/api/me/settings", params: body, headers: auth(token), as: :json
      assert_response :bad_request, body.inspect
    end
    assert_equal({}, User.last.settings.reload.models)
  end

  test "runs" do
    token = register["token"]
    user = User.last
    user.settings.update!(provider: "gemini", model: "gemini-pro")
    project = Project.create!(user:, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo", status: "ready")

    post "/api/agent_runs", params: { project_id: project.id, prompt: "  " }, headers: auth(token), as: :json
    assert_response :bad_request
    post "/api/agent_runs", params: { project_id: project.id + 1, prompt: "x" }, headers: auth(token), as: :json
    assert_equal({ "error" => "project not found" }, response.parsed_body)

    post "/api/agent_runs", params: { project_id: project.id, prompt: " Add login " }, headers: auth(token), as: :json
    assert_response :created
    run = response.parsed_body
    assert_equal [ "queued", "Add login", "gemini", "gemini-pro" ], run.values_at("status", "prompt", "provider", "model")

    post "/api/agent_runs", params: { project_id: project.id, prompt: "follow up", parent_run_id: run["id"], provider: "claude_code" }, headers: auth(token), as: :json
    assert_response :created
    assert_equal [ run["id"], "claude_code", nil ], response.parsed_body.values_at("parent_run_id", "provider", "model")

    get "/api/agent_runs", params: { project_id: project.id, status: "queued", limit: 1 }, headers: auth(token)
    assert_equal 1, response.parsed_body.size

    png = "\x89PNG\r\n\x1a\nfake".b
    images = [ { content_type: "image/png", data: Base64.strict_encode64(png) }, { data: "data:image/gif;base64,#{Base64.strict_encode64("GIF89a")}" } ]
    post "/api/agent_runs", params: { project_id: project.id, prompt: "like this", images: }, headers: auth(token), as: :json
    assert_response :created
    with_images = response.parsed_body
    assert_equal 2, with_images["image_count"]
    assert_not with_images.key?("images")
    get "/api/agent_runs/#{with_images["id"]}/images/0", headers: auth(token)
    assert_equal [ png, "image/png" ], [ response.body.b, response.media_type ]
    get "/api/agent_runs/#{with_images["id"]}/images/1", headers: auth(token)
    assert_equal "image/gif", response.media_type
    get "/api/agent_runs/#{with_images["id"]}/images/2", headers: auth(token)
    assert_response :not_found
    [ [ { content_type: "text/plain", data: "eA==" } ], [ { content_type: "image/png", data: "not base64!" } ], "x",
      Array.new(AgentRunImage::MAX_COUNT + 1) { images.first } ].each do |bad|
      post "/api/agent_runs", params: { project_id: project.id, prompt: "x", images: bad }, headers: auth(token), as: :json
      assert_response :bad_request
    end
    assert_equal 2, AgentRunImage.count, "nothing saved for rejected runs"
    AgentRun.find(with_images["id"]).destroy!

    patch "/api/agent_runs/#{run["id"]}", params: { prompt: "Add logout" }, headers: auth(token), as: :json
    assert_equal "Add logout", response.parsed_body["prompt"]

    post "/api/agent_runs/#{run["id"]}/cancel", headers: auth(token)
    assert_response :ok
    assert_equal "cancelled", response.parsed_body["status"]
    post "/api/agent_runs/#{run["id"]}/cancel", headers: auth(token)
    assert_equal({ "error" => "run is already cancelled" }, response.parsed_body)
    patch "/api/agent_runs/#{run["id"]}", params: { prompt: "x" }, headers: auth(token), as: :json
    assert_response :conflict

    post "/api/agent_runs/#{run["id"]}/review", params: { status: "reviewed" }, headers: auth(token), as: :json
    assert_response :conflict
    AgentRun.find(run["id"]).update!(status: "completed")
    post "/api/agent_runs/#{run["id"]}/review", params: { status: "nope" }, headers: auth(token), as: :json
    assert_response :bad_request
    post "/api/agent_runs/#{run["id"]}/review", params: { status: "rejected" }, headers: auth(token), as: :json
    assert_equal "rejected", response.parsed_body["status"]
    get "/api/agent_runs", params: { exclude_status: "reviewed,rejected" }, headers: auth(token)
    assert_equal [ "queued" ], response.parsed_body.pluck("status")

    AgentRun.find(run["id"]).update!(status: "running")
    delete "/api/agent_runs/#{run["id"]}", headers: auth(token)
    assert_response :conflict
    delete "/api/projects/#{project.id}", headers: auth(token)
    assert_response :conflict
    AgentRun.find(run["id"]).update!(status: "failed")
    delete "/api/agent_runs/#{run["id"]}", headers: auth(token)
    assert_response :no_content
    delete "/api/projects/#{project.id}", headers: auth(token)
    assert_response :no_content
    assert_equal 0, AgentRun.count
  end

  test "projects can be renamed" do
    token = register["token"]
    project = Project.create!(user: User.last, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")
    patch "/api/projects/#{project.id}", params: { name: " " }, headers: auth(token), as: :json
    assert_response :bad_request
    patch "/api/projects/#{project.id}", params: { name: " Website " }, headers: auth(token), as: :json
    assert_equal "Website", response.parsed_body["name"]
  end

  test "projects link to a task tracker project" do
    token = register["token"]
    project = Project.create!(user: User.last, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")

    patch "/api/projects/#{project.id}", params: { task_tracker: "asana", task_tracker_id: "1" }, headers: auth(token), as: :json
    assert_equal({ "error" => "Task tracker is not included in the list" }, response.parsed_body)
    patch "/api/projects/#{project.id}", params: { task_tracker: "jira", task_tracker_id: " " }, headers: auth(token), as: :json
    assert_equal({ "error" => "task_tracker_id is required with task_tracker" }, response.parsed_body)

    patch "/api/projects/#{project.id}", params: { task_tracker: "jira", task_tracker_id: "10000" }, headers: auth(token), as: :json
    assert_response :ok
    assert_equal [ "Repo", "jira", "10000" ], response.parsed_body.values_at("name", "task_tracker", "task_tracker_id")

    # Renaming keeps the link; a null tracker removes it.
    patch "/api/projects/#{project.id}", params: { name: "Website" }, headers: auth(token), as: :json
    assert_equal [ "Website", "jira", "10000" ], response.parsed_body.values_at("name", "task_tracker", "task_tracker_id")
    patch "/api/projects/#{project.id}", params: { task_tracker: nil, task_tracker_id: "10000" }, headers: auth(token), as: :json
    assert_equal [ nil, nil ], response.parsed_body.values_at("task_tracker", "task_tracker_id")
  end

  test "admins manage users" do
    admin = register["token"]
    assert User.last.admin_of?(Organization.last)
    member = register(email: "bo@example.com")["token"]
    join("bo@example.com")
    assert_not User.last.admin_of?(Organization.first)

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

    # Existing accounts are just added; their account only changes if every
    # organization they're in is one the admin manages.
    other = User.register!(email: "di@example.com", name: "Di", password: "password123")
    post "/api/users", params: { email: "di@example.com" }, headers: auth(admin), as: :json
    assert_response :created
    assert_equal [ other.id, false ], response.parsed_body.values_at("id", "admin")
    post "/api/users", params: { email: "di@example.com" }, headers: auth(admin), as: :json
    assert_response :conflict
    patch "/api/users/#{other.id}", params: { name: "Diana" }, headers: auth(admin), as: :json
    assert_response :forbidden
    patch "/api/users/#{other.id}", params: { admin: true }, headers: auth(admin), as: :json
    assert_equal true, response.parsed_body["admin"]

    delete "/api/users/#{other.id}", headers: auth(admin)
    assert_response :no_content
    assert_not Organization.first.member?(other)
    get "/api/users/#{other.id}", headers: auth(admin)
    assert_response :not_found
  end

  test "users only see their own projects and runs" do
    other = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    project = Project.create!(user: other, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo")
    run = AgentRun.create!(user: other, project:, prompt: "x", provider: "claude_code")
    token = register["token"]

    get "/api/projects/#{project.id}", headers: auth(token)
    assert_response :not_found
    get "/api/agent_runs/#{run.id}", headers: auth(token)
    assert_response :not_found
    get "/api/projects", headers: auth(token)
    assert_equal [], response.parsed_body
  end

  test "admins see every project and assign users to them" do
    admin = register["token"]
    owner = join(User.register!(email: "bo@example.com", name: "Bo", password: "password123"))
    project = Project.create!(user: owner, name: "Repo", repo_url: "git@host:org/repo.git", repo_name: "repo", status: "ready")
    run = AgentRun.create!(user: owner, project:, prompt: "x", provider: "claude_code")
    member = register(email: "cy@example.com")["token"]
    cy = join(User.last)

    get "/api/projects", headers: auth(admin)
    assert_equal [ project.id ], response.parsed_body.pluck("id")
    get "/api/agent_runs/#{run.id}", headers: auth(admin)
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
    get "/api/agent_runs", headers: auth(member)
    assert_equal [ run.id ], response.parsed_body.pluck("id")
    post "/api/agent_runs", params: { project_id: project.id, prompt: "y" }, headers: auth(member), as: :json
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

  test "projects can be linked to a task tracker project when created" do
    token = register["token"]
    # The link is checked before the repository is.
    post "/api/projects", params: { name: "x", repo_url: "https://example.com/org/site.git", task_tracker: "asana", task_tracker_id: "1" },
      headers: auth(token), as: :json
    assert_equal({ "error" => "Task tracker is not included in the list" }, response.parsed_body)

    cloner = ProjectCloner.singleton_class
    cloner.alias_method :original_remote_branches, :remote_branches
    cloner.alias_method :original_start, :start
    cloner.define_method(:remote_branches) { |*| %w[main] }
    cloner.define_method(:start) { |*| }
    post "/api/projects", params: { name: "Site", repo_url: "https://example.com/org/site.git", task_tracker: "trello", task_tracker_id: "b1" },
      headers: auth(token), as: :json
    assert_response :accepted
    assert_equal [ "trello", "b1" ], response.parsed_body.values_at("task_tracker", "task_tracker_id")
  ensure
    if cloner&.method_defined?(:original_start)
      cloner.alias_method :remote_branches, :original_remote_branches
      cloner.alias_method :start, :original_start
      cloner.remove_method :original_remote_branches, :original_start
    end
  end

  test "dispatcher claims one run per ready project" do
    user = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    ready = Project.create!(user:, name: "A", repo_url: "git@host:a.git", repo_name: "a", status: "ready")
    cloning = Project.create!(user:, name: "B", repo_url: "git@host:b.git", repo_name: "b")
    first = AgentRun.create!(user:, project: ready, prompt: "1", provider: "claude_code")
    AgentRun.create!(user:, project: ready, prompt: "2", provider: "claude_code")
    AgentRun.create!(user:, project: cloning, prompt: "3", provider: "claude_code")

    assert_equal [ first.id ], AgentRun.claim_next(10).map(&:id)
    assert_empty AgentRun.claim_next(10)
    assert_equal 1, AgentRun.fail_orphaned
  end

  test "health and unknown api paths" do
    get "/healthz"
    assert_equal "ok", response.parsed_body["status"]
    assert_equal "pulse", response.parsed_body["service"]
    get "/api/nope"
    assert_response :not_found
    assert_equal({ "error" => "not found" }, response.parsed_body)
  end
end
