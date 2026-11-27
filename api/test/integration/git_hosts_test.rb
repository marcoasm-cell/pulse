require "test_helper"

class GitHostsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
  end

  teardown { Trackers.transport = nil }

  def fake(responses)
    Trackers.transport = TrackersTest::FakeTransport.new(responses)
  end

  def connect(**params)
    post "/api/me/git_hosts", params:, headers: auth(@token), as: :json
    response.parsed_body
  end

  test "connecting a git host checks the token and never returns it" do
    fake("GET api.github.com/user" => [ 200, { login: "ana" } ])

    connect(source: "bitbucket", token: "t")
    assert_response :bad_request
    assert_equal({ "error" => "token is required" }, connect(source: "github"))
    assert_equal({ "error" => "Base url is required" }, connect(source: "gitea", token: "t"))
    assert_equal({ "error" => "Base url must be an https URL" }, connect(source: "gitea", base_url: "http://git.example.com", token: "t"))

    body = connect(source: "github", token: " ghp-secret ")
    assert_response :created
    assert_equal [ "github", nil, "github.com", "ana", true ], body.values_at("source", "base_url", "host", "account", "has_token")
    assert_not body.key?("token")
    assert_equal "ghp-secret", @user.git_hosts.last.token
    assert_equal "Bearer ghp-secret", Trackers.transport.requests.last[:headers]["Authorization"]

    # One connection per host.
    assert_equal({ "error" => "github.com is already connected" }, connect(source: "github", token: "other"))
    assert_response :conflict

    # An empty token keeps the saved one.
    patch "/api/me/git_hosts/#{body["id"]}", params: { token: "" }, headers: auth(@token), as: :json
    assert_response :ok
    assert_equal "Bearer ghp-secret", Trackers.transport.requests.last[:headers]["Authorization"]

    get "/api/me/git_hosts", headers: auth(@token)
    assert_equal [ "github.com" ], response.parsed_body.map { |h| h["host"] }

    delete "/api/me/git_hosts/#{body["id"]}", headers: auth(@token)
    assert_response :no_content
    delete "/api/me/git_hosts/#{body["id"]}", headers: auth(@token)
    assert_response :not_found
  end

  test "bad tokens are not saved" do
    fake("GET gitlab.com/api/v4/user" => [ 401, { message: "401 Unauthorized" } ])
    connect(source: "gitlab", token: "nope")
    assert_equal({ "error" => "could not connect to gitlab.com: access denied (HTTP 401); check the credentials" }, response.parsed_body)
    assert_empty @user.git_hosts
  end

  test "any number of self-hosted instances, each with its own API" do
    fake("GET gitlab.com/api/v4/user" => [ 200, { username: "ana" } ],
      "GET git.companyx.com/api/v4/user" => [ 200, { username: "ana.x" } ],
      "GET git.companyy.com/api/v4/user" => [ 200, { username: "ana.y" } ],
      "GET ghe.acme.com/api/v3/user" => [ 200, { login: "ana-ghe" } ],
      "GET codeberg.org/api/v1/user" => [ 200, { login: "ana-cb" } ])

    connect(source: "gitlab", token: "t")
    x = connect(source: "gitlab", base_url: "https://Git.CompanyX.com/", token: "t")
    assert_equal [ "https://git.companyx.com", "git.companyx.com", "ana.x" ], x.values_at("base_url", "host", "account")
    connect(source: "gitlab", base_url: "https://git.companyy.com:8443", token: "t")
    connect(source: "github", base_url: "https://ghe.acme.com", token: "t")
    connect(source: "gitea", base_url: "https://codeberg.org", token: "t")
    assert_equal "token t", Trackers.transport.requests.last[:headers]["Authorization"]

    get "/api/me/git_hosts", headers: auth(@token)
    assert_equal [ "codeberg.org", "ghe.acme.com", "git.companyx.com", "git.companyy.com:8443", "gitlab.com" ],
      response.parsed_body.map { |h| h["host"] }

    # Moving a connection onto a host that's already connected is refused.
    patch "/api/me/git_hosts/#{x["id"]}", params: { base_url: "https://codeberg.org" }, headers: auth(@token), as: :json
    assert_response :conflict
  end

  test "each repository gets the token of its own host, and only that host" do
    GitHost.create!(user: @user, source: "github", token: "gh", account: "ana")
    GitHost.create!(user: @user, source: "gitlab", token: "gl", account: "ana")
    GitHost.create!(user: @user, source: "gitlab", base_url: "https://git.companyx.com", token: "cx", account: "ana")
    GitHost.create!(user: @user, source: "gitea", base_url: "https://codeberg.org:8443", token: "cb", account: "ana-cb")

    github = @user.git_auth_for("https://x-access-token@GitHub.com/acme/app.git")
    assert_equal [ "x-access-token", "gh", "https://github.com/" ], [ github.username, github.token, github.url ]
    gitlab = @user.git_auth_for("https://gitlab.com/acme/app.git")
    assert_equal [ "oauth2", "gl", "https://gitlab.com/" ], [ gitlab.username, gitlab.token, gitlab.url ]
    companyx = @user.git_auth_for("https://git.companyx.com/team/app.git")
    assert_equal [ "oauth2", "cx", "https://git.companyx.com/" ], [ companyx.username, companyx.token, companyx.url ]
    codeberg = @user.git_auth_for("https://codeberg.org:8443/acme/app.git")
    assert_equal [ "ana-cb", "cb", "https://codeberg.org:8443/" ], [ codeberg.username, codeberg.token, codeberg.url ]

    # No token for other hosts (not even a look-alike), other ports or SSH.
    assert_equal Git::NO_AUTH, @user.git_auth_for("https://github.com.evil.example/acme/app.git")
    assert_equal Git::NO_AUTH, @user.git_auth_for("https://gitlab.com:8443/acme/app.git")
    assert_equal Git::NO_AUTH, @user.git_auth_for("git@github.com:acme/app.git")
    assert_equal Git::NO_AUTH, User.register!(email: "bruno@example.com", name: "B", password: "password123")
      .git_auth_for("https://github.com/acme/app.git")
  end

  test "creating a project on a host that isn't connected says where to connect it" do
    post "/api/projects", params: { name: "x", repo_url: "https://git.invalid/acme/repo.git" }, headers: auth(@token), as: :json
    assert_response :bad_request
    assert_match(/connect git\.invalid in Settings → Git hosts\z/, response.parsed_body["error"])
  end
end
