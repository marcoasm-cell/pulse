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

    # An empty token keeps the saved one.
    patch "/api/me/git_hosts/#{body["id"]}", params: { token: "" }, headers: auth(@token), as: :json
    assert_response :ok
    assert_equal "Bearer ghp-secret", Trackers.transport.requests.last[:headers]["Authorization"]

    # Several connections for the same host, e.g. two accounts.
    fake("GET api.github.com/user" => [ 200, { login: "ana-work" } ])
    work = connect(source: "github", token: "ghp-work")
    assert_response :created
    assert_equal [ "github.com", "ana-work" ], work.values_at("host", "account")

    get "/api/me/git_hosts", headers: auth(@token)
    assert_equal [ [ "github.com", "ana" ], [ "github.com", "ana-work" ] ], response.parsed_body.map { |h| h.values_at("host", "account") }

    delete "/api/me/git_hosts/#{body["id"]}", headers: auth(@token)
    assert_response :no_content
    delete "/api/me/git_hosts/#{body["id"]}", headers: auth(@token)
    assert_response :not_found
  end

  test "connecting a git host saves who the token's owner commits as" do
    # GitHub: the public email, else the account's noreply address.
    fake("GET api.github.com/user" => [ 200, { login: "ana", id: 42, name: "Ana Silva", email: nil } ])
    connect(source: "github", token: "t")
    assert_equal [ "Ana Silva", "42+ana@users.noreply.github.com" ], GitHost.order(:id).last.values_at(:author_name, :author_email)

    fake("GET api.github.com/user" => [ 200, { login: "ana", id: 42, name: nil, email: "ana@example.com" } ])
    patch "/api/me/git_hosts/#{GitHost.order(:id).last.id}", params: { token: "" }, headers: auth(@token), as: :json
    assert_equal Git::Identity.new(name: "ana", email: "ana@example.com"), GitHost.order(:id).last.commit_author

    # GitLab: the commit email picked there, else the primary one.
    fake("GET gitlab.com/api/v4/user" => [ 200, { username: "ana", name: "Ana", email: "ana@corp.com", commit_email: "1-ana@users.noreply.gitlab.com" } ])
    connect(source: "gitlab", name: "gl", token: "t")
    assert_equal Git::Identity.new(name: "Ana", email: "1-ana@users.noreply.gitlab.com"), GitHost.order(:id).last.commit_author

    # Gitea without an email: no commit author, the configured one is used.
    fake("GET git.example.com/api/v1/user" => [ 200, { login: "ana", full_name: "", email: "" } ])
    connect(source: "gitea", name: "gt", base_url: "https://git.example.com", token: "t")
    assert_nil GitHost.order(:id).last.commit_author
  end

  test "bad tokens are not saved" do
    fake("GET gitlab.com/api/v4/user" => [ 401, { message: "401 Unauthorized" } ])
    connect(source: "gitlab", token: "nope")
    assert_equal({ "error" => "could not connect to gitlab.com: access denied (HTTP 401); check the credentials" }, response.parsed_body)
    assert_empty @user.git_hosts

    # A host of another kind that answers without an account.
    fake("GET gitlab.com/api/v3/user" => [ 200, { message: "ok" } ])
    connect(source: "github", base_url: "https://gitlab.com", token: "glpat")
    assert_equal({ "error" => "could not connect to gitlab.com: it didn't say who the token belongs to; check it's a github server" },
      response.parsed_body)
    assert_empty @user.git_hosts
  end

  test "git hosts are named, uniquely per user" do
    fake("GET api.github.com/user" => [ 200, { login: "ana" } ])

    work = connect(source: "github", name: "  Work GitHub ", token: "t")
    assert_equal [ "Work GitHub", "ana" ], work.values_at("name", "account")
    assert_equal({ "error" => "Name has already been taken" }, connect(source: "github", name: "work github", token: "t"))
    assert_equal({ "error" => "Name can't be blank" }, connect(source: "github", name: " ", token: "t"))
    assert_equal "ana", connect(source: "github", token: "t")["name"]

    patch "/api/me/git_hosts/#{work["id"]}", params: { name: "Personal" }, headers: auth(@token), as: :json
    assert_equal "Personal", response.parsed_body["name"]
    patch "/api/me/git_hosts/#{work["id"]}", params: { name: "ANA" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "Name has already been taken" }, response.parsed_body)

    # Another user can use the same names.
    other = register(email: "bruno@example.com")["token"]
    post "/api/me/git_hosts", params: { source: "github", name: "Personal", token: "t" }, headers: auth(other), as: :json
    assert_response :created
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

    # Named after the account unless given a name; listed by name.
    get "/api/me/git_hosts", headers: auth(@token)
    assert_equal [ %w[ana gitlab.com], %w[ana-cb codeberg.org], %w[ana-ghe ghe.acme.com], %w[ana.x git.companyx.com], %w[ana.y git.companyy.com:8443] ],
      response.parsed_body.map { |h| h.values_at("name", "host") }

    # A connection projects use can't move to another host.
    Project.create!(user: @user, name: "App", repo_url: "https://git.companyx.com/team/app.git", repo_name: "app", git_host_id: x["id"])
    patch "/api/me/git_hosts/#{x["id"]}", params: { base_url: "https://git.companyy.com" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "Base url can't move to another host while projects use this connection" }, response.parsed_body)
  end

  test "a project uses the token of its git host, which must be on its repository's host" do
    gh = GitHost.create!(user: @user, source: "github", name: "gh", token: "gh", account: "ana")
    gl = GitHost.create!(user: @user, source: "gitlab", name: "gl", token: "gl", account: "ana")
    cx = GitHost.create!(user: @user, source: "gitlab", base_url: "https://git.companyx.com", name: "cx", token: "cx", account: "ana")
    cb = GitHost.create!(user: @user, source: "gitea", base_url: "https://codeberg.org:8443", name: "cb", token: "cb", account: "ana-cb")
    project = ->(url, git_host) { Project.new(user: @user, name: "x", repo_url: url, repo_name: "x", git_host:) }

    github = project.("https://x-access-token@GitHub.com/acme/app.git", gh).git_auth
    assert_equal [ "x-access-token", "gh", "https://github.com/" ], [ github.username, github.token, github.url ]
    gitlab = project.("https://gitlab.com/acme/app.git", gl).git_auth
    assert_equal [ "oauth2", "gl", "https://gitlab.com/" ], [ gitlab.username, gitlab.token, gitlab.url ]
    companyx = project.("https://git.companyx.com/team/app.git", cx).git_auth
    assert_equal [ "oauth2", "cx", "https://git.companyx.com/" ], [ companyx.username, companyx.token, companyx.url ]
    codeberg = project.("https://codeberg.org:8443/acme/app.git", cb).git_auth
    assert_equal [ "ana-cb", "cb", "https://codeberg.org:8443/" ], [ codeberg.username, codeberg.token, codeberg.url ]
    assert_equal Git::NO_AUTH, project.("git@github.com:acme/app.git", nil).git_auth

    # Never on another host (not even a look-alike), another port, SSH, or someone else's.
    [ "https://github.com.evil.example/acme/app.git", "https://github.com:8443/acme/app.git", "git@github.com:acme/app.git" ].each do |url|
      assert_equal [ "Git host is for github.com, not this repository's host" ], project.(url, gh).tap(&:validate).errors.full_messages
    end
    bruno = User.register!(email: "bruno@example.com", name: "B", password: "password123")
    other = Project.new(user: bruno, name: "x", repo_url: "https://github.com/acme/app.git", repo_name: "x", git_host: gh)
    assert_equal [ "Git host must be one of the project owner's in its organization" ], other.tap(&:validate).errors.full_messages
    # Nor one of the owner's in another organization.
    elsewhere = Organization.create_for!(@user, name: "Elsewhere")
    other = Project.new(organization: elsewhere, user: @user, name: "x", repo_url: "https://github.com/acme/app.git", repo_name: "x", git_host: gh)
    assert_equal [ "Git host must be one of the project owner's in its organization" ], other.tap(&:validate).errors.full_messages

    assert_equal [ gh ], GitHosts.for_url(@user, gh.organization, "https://GitHub.com/acme/app.git").to_a
    assert_empty GitHosts.for_url(@user, elsewhere, "https://GitHub.com/acme/app.git")
    assert_empty GitHosts.for_url(@user, gh.organization, "git@github.com:acme/app.git")
  end

  test "projects are created and switched between git hosts" do
    personal = GitHost.create!(user: @user, source: "github", name: "personal", token: "personal", account: "ana")
    url = "https://github.com/acme/app.git"
    checked = stub_cloner

    # The only connection for the host is used by default.
    post "/api/projects", params: { name: "App", repo_url: url }, headers: auth(@token), as: :json
    assert_response :accepted
    app = Project.find(response.parsed_body["id"])
    assert_equal [ personal.id, personal.id ], [ response.parsed_body["git_host_id"], app.git_host_id ]
    assert_equal "personal", checked.last.token

    # With several, one has to be chosen.
    work = GitHost.create!(user: @user, source: "github", name: "work", token: "work", account: "ana-work")
    create = ->(**params) { post "/api/projects", params: { name: "Site", repo_url: "https://github.com/acme/site.git", **params }, headers: auth(@token), as: :json }
    create.()
    assert_equal({ "error" => "github.com has 2 git hosts connected; choose one with git_host_id" }, response.parsed_body)
    create.(git_host_id: GitHost.create!(user: User.register!(email: "b@example.com", name: "B", password: "password123"),
      source: "github", name: "theirs", token: "theirs").id)
    assert_match(/\Agit host \d+ not found\z/, response.parsed_body["error"])
    create.(git_host_id: GitHost.create!(user: @user, source: "gitlab", name: "gl", token: "gl").id)
    assert_equal({ "error" => "Git host is for gitlab.com, not this repository's host" }, response.parsed_body)
    create.(git_host_id: work.id)
    assert_response :accepted
    assert_equal "work", checked.last.token
    create.(name: "Public", repo_url: "https://github.com/acme/public.git", git_host_id: nil)
    assert_response :accepted
    assert_nil response.parsed_body["git_host_id"]
    assert_equal Git::NO_AUTH, checked.last

    # Switching checks the new credentials reach the repository.
    patch "/api/projects/#{app.id}", params: { git_host_id: work.id }, headers: auth(@token), as: :json
    assert_response :ok
    assert_equal [ work.id, "work" ], [ app.reload.git_host_id, checked.last.token ]
    count = checked.size
    patch "/api/projects/#{app.id}", params: { name: "Renamed" }, headers: auth(@token), as: :json
    assert_equal [ work.id, count ], [ app.reload.git_host_id, checked.size ], "unchanged, not re-checked"

    # A connection in use can't be disconnected.
    delete "/api/me/git_hosts/#{work.id}", headers: auth(@token)
    assert_equal({ "error" => "used by Renamed, Site; link them to another git host first" }, response.parsed_body)
    assert_response :conflict
    delete "/api/me/git_hosts/#{personal.id}", headers: auth(@token)
    assert_response :no_content
  ensure
    unstub_cloner
  end

  test "runs use the project's git host, whoever starts them" do
    owner = GitHost.create!(user: @user, source: "github", name: "owners", token: "owners", account: "ana")
    project = Project.create!(user: @user, name: "App", repo_url: "https://github.com/acme/app.git", repo_name: "app", git_host: owner)
    member = User.register!(email: "cy@example.com", name: "Cy", password: "password123")
    GitHost.create!(user: member, source: "github", name: "members", token: "members", account: "cy")
    run = AgentRun.create!(user: member, project:, prompt: "x", provider: "claude_code")

    assert_equal "owners", run.project.git_auth.token
  end

  test "projects can create a new repository on a git host, with main and dev" do
    gh = GitHost.create!(user: @user, source: "github", name: "personal", token: "t", account: "ana")
    gl = GitHost.create!(user: @user, source: "gitlab", name: "gl", token: "t", account: "ana")
    gt = GitHost.create!(user: @user, source: "gitea", name: "cb", base_url: "https://codeberg.org", token: "t", account: "ana")
    checked = stub_cloner
    fake("POST api.github.com/user/repos" => [ 201, { full_name: "ana/site", default_branch: "main", clone_url: "https://github.com/ana/site.git" } ],
      "GET api.github.com/repos/ana/site/git/ref/heads/main" => [ 200, { object: { sha: "abc" } } ],
      "POST api.github.com/repos/ana/site/git/refs" => [ 201, {} ],
      "POST gitlab.com/api/v4/projects" => [ 201, { id: 7, default_branch: "main", http_url_to_repo: "https://gitlab.com/ana/api.git" } ],
      "POST gitlab.com/api/v4/projects/7/repository/branches" => [ 201, {} ],
      "POST codeberg.org/api/v1/user/repos" => [ 201, { full_name: "ana/docs", default_branch: "main", clone_url: "https://codeberg.org/ana/docs.git" } ],
      "POST codeberg.org/api/v1/repos/ana/docs/branches" => [ 201, {} ])
    create = ->(**params) { post "/api/projects", params: { name: "x", create_repo: true, **params }, headers: auth(@token), as: :json }

    create.(repo_name: "site", git_host_id: gh.id)
    assert_response :accepted
    assert_equal [ "https://github.com/ana/site.git", "site", gh.id ], response.parsed_body.values_at("repo_url", "repo_name", "git_host_id")
    requests = Trackers.transport.requests
    assert_equal({ "name" => "site", "private" => true, "auto_init" => true }, requests[0][:body])
    assert_equal({ "ref" => "refs/heads/dev", "sha" => "abc" }, requests[2][:body])
    assert_equal "t", checked.last.token

    create.(repo_name: "api", git_host_id: gl.id, private: false)
    assert_equal "https://gitlab.com/ana/api.git", response.parsed_body["repo_url"]
    assert_equal "public", Trackers.transport.requests[-2][:body]["visibility"]
    assert_equal({ "branch" => "dev", "ref" => "main" }, Trackers.transport.requests.last[:body])

    create.(repo_name: "docs", git_host_id: gt.id)
    assert_equal "https://codeberg.org/ana/docs.git", response.parsed_body["repo_url"]
    assert_equal({ "new_branch_name" => "dev", "old_branch_name" => "main" }, Trackers.transport.requests.last[:body])

    # Checked before anything is created.
    count = Trackers.transport.requests.size
    create.(repo_name: "site")
    assert_equal({ "error" => "git_host_id is required to create a repository" }, response.parsed_body)
    create.(repo_name: "a/b", git_host_id: gh.id)
    assert_response :bad_request
    create.(repo_name: "site", git_host_id: gh.id)
    assert_response :conflict
    assert_equal count, Trackers.transport.requests.size

    fake("POST api.github.com/user/repos" => [ 422, { message: "name already exists" } ])
    create.(repo_name: "taken", git_host_id: gh.id)
    assert_equal({ "error" => "could not create the repository on github.com: HTTP 422; a repository called taken may already exist, or the name isn't allowed" },
      response.parsed_body)
  ensure
    unstub_cloner
  end

  test "creating a project on a host that isn't connected says where to connect it" do
    post "/api/projects", params: { name: "x", repo_url: "https://git.invalid/acme/repo.git" }, headers: auth(@token), as: :json
    assert_response :bad_request
    assert_match(/connect git\.invalid in Settings → Git hosts\z/, response.parsed_body["error"])
  end

  private
    # Records the credentials each repository check is made with, and doesn't clone.
    def stub_cloner
      checked = []
      cloner = ProjectCloner.singleton_class
      cloner.alias_method :original_remote_branches, :remote_branches
      cloner.alias_method :original_start, :start
      cloner.define_method(:remote_branches) { |_url, auth| checked << auth; %w[main] }
      cloner.define_method(:start) { |*| }
      checked
    end

    def unstub_cloner
      cloner = ProjectCloner.singleton_class
      return unless cloner.method_defined?(:original_start)

      cloner.alias_method :remote_branches, :original_remote_branches
      cloner.alias_method :start, :original_start
      cloner.remove_method :original_remote_branches, :original_start
    end
end
