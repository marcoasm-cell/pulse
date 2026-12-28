require "test_helper"

class OrganizationsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @home = Organization.last
  end

  def switch(id, token: @token)
    post "/api/organizations/#{id}/switch", headers: auth(token), as: :json
    response.parsed_body
  end

  test "users create organizations and switch between them" do
    post "/api/organizations", params: { name: " " }, headers: auth(@token), as: :json
    assert_equal({ "error" => "name is required" }, response.parsed_body)
    post "/api/organizations", params: { name: " Acme " }, headers: auth(@token), as: :json
    assert_response :created
    acme = response.parsed_body
    assert_equal [ "Acme", "admin" ], acme.values_at("name", "role")

    get "/api/organizations", headers: auth(@token)
    assert_equal [ "Ana", "Acme" ], response.parsed_body.pluck("name")

    # The token says which one they work in; the first they joined by default.
    get "/api/me", headers: auth(@token)
    assert_equal @home.id, response.parsed_body.dig("organization", "id")
    body = switch(acme["id"])
    assert_equal [ acme["id"], true ], [ body.dig("user", "organization", "id"), body.dig("user", "admin") ]
    get "/api/me", headers: auth(body["token"])
    assert_equal [ "Ana", "Acme" ], response.parsed_body["organizations"].pluck("name")
    assert_equal acme["id"], response.parsed_body.dig("organization", "id")

    patch "/api/organizations/#{acme["id"]}", params: { name: "Acme Inc" }, headers: auth(@token), as: :json
    assert_equal "Acme Inc", response.parsed_body["name"]

    # Not into someone else's.
    other = Organization.create_for!(User.register!(email: "bo@example.com", name: "Bo", password: "password123"), name: "Theirs")
    switch(other.id)
    assert_response :not_found
    patch "/api/organizations/#{other.id}", params: { name: "Mine" }, headers: auth(@token), as: :json
    assert_response :not_found
  end

  test "admins set the organization's logo, members see it" do
    png = "\x89PNG\r\n\x1a\nlogo".b
    get "/api/organizations/#{@home.id}/logo", headers: auth(@token)
    assert_response :not_found

    put "/api/organizations/#{@home.id}/logo", params: { data: "data:image/svg+xml;base64,PHN2Zy8+" }, headers: auth(@token), as: :json
    assert_response :bad_request
    put "/api/organizations/#{@home.id}/logo", params: { data: "data:image/png;base64,#{Base64.strict_encode64(png)}" },
      headers: auth(@token), as: :json
    assert_response :success
    assert response.parsed_body["logo_updated_at"]
    get "/api/me", headers: auth(@token)
    assert response.parsed_body.dig("organization", "logo_updated_at")

    # Members see it but can't change it.
    User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    join("bo@example.com", @home)
    post "/api/auth/login", params: { email: "bo@example.com", password: "password123" }, as: :json
    bo_token = response.parsed_body["token"]
    get "/api/organizations/#{@home.id}/logo", headers: auth(bo_token)
    assert_equal [ "image/png", png ], [ response.media_type, response.body.b ]
    delete "/api/organizations/#{@home.id}/logo", headers: auth(bo_token)
    assert_response :forbidden

    delete "/api/organizations/#{@home.id}/logo", headers: auth(@token)
    assert_nil response.parsed_body["logo_updated_at"]
    get "/api/organizations/#{@home.id}/logo", headers: auth(@token)
    assert_response :not_found
  end

  test "projects, credentials and chats are per organization" do
    post "/api/organizations", params: { name: "Acme" }, headers: auth(@token), as: :json
    acme = Organization.find(response.parsed_body["id"])
    acme_token = switch(acme.id)["token"]

    home_project = Project.create!(organization: @home, user: @user, name: "Home", repo_url: "git@host:org/home.git", repo_name: "home", status: "ready")
    acme_project = Project.create!(organization: acme, user: @user, name: "Acme", repo_url: "git@host:org/acme.git", repo_name: "acme", status: "ready")
    get "/api/projects", headers: auth(@token)
    assert_equal [ home_project.id ], response.parsed_body.pluck("id")
    get "/api/projects", headers: auth(acme_token)
    assert_equal [ acme_project.id ], response.parsed_body.pluck("id")
    get "/api/projects/#{home_project.id}", headers: auth(acme_token)
    assert_response :not_found

    # A different token for the same tracker in each.
    Integration.create!(organization: @home, user: @user, source: "github", token: "home-token")
    Integration.create!(organization: acme, user: @user, source: "github", token: "acme-token")
    get "/api/me/integrations", headers: auth(acme_token)
    assert_equal [ acme.id ], response.parsed_body.pluck("organization_id")
    assert_equal "acme-token", @user.integrations.find_by(organization: acme).token

    GitHost.create!(organization: acme, user: @user, source: "github", name: "work", token: "w", account: "ana")
    get "/api/me/git_hosts", headers: auth(@token)
    assert_empty response.parsed_body
    get "/api/me/git_hosts", headers: auth(acme_token)
    assert_equal [ "work" ], response.parsed_body.pluck("name")

    chat = Chat.create!(organization: acme, user: @user, title: "t", provider: "claude_code")
    get "/api/chats", headers: auth(@token)
    assert_empty response.parsed_body
    get "/api/chats", headers: auth(acme_token)
    assert_equal [ chat.id ], response.parsed_body.pluck("id")
  end

  test "admins are per organization" do
    bo = User.register!(email: "bo@example.com", name: "Bo", password: "password123")
    post "/api/auth/login", params: { email: "bo@example.com", password: "password123" }, as: :json
    bo_token = response.parsed_body["token"]

    # Ana adds Bo to her organization as a member; Bo is still the admin of his own.
    post "/api/users", params: { email: "bo@example.com" }, headers: auth(@token), as: :json
    assert_response :created
    get "/api/users", headers: auth(bo_token)
    assert_equal [ "bo@example.com" ], response.parsed_body.pluck("email")
    home = switch(@home.id, token: bo_token)
    assert_equal false, home.dig("user", "admin")
    get "/api/users", headers: auth(home["token"])
    assert_response :forbidden

    # Removed from it, their token falls back to their own.
    delete "/api/users/#{bo.id}", headers: auth(@token)
    get "/api/me", headers: auth(home["token"])
    assert_equal [ "Bo", true ], [ response.parsed_body.dig("organization", "name"), response.parsed_body["admin"] ]
  end
end
