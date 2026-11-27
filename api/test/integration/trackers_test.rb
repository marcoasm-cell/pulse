require "test_helper"

class TrackersTest < ActionDispatch::IntegrationTest
  # Answers tracker requests from canned `"GET host/path" => [status, body]`
  # responses and records them.
  class FakeTransport
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def call(method, uri, headers, body)
      @requests << { uri:, headers:, body: body && JSON.parse(body) }
      status, data = @responses.fetch("#{method.upcase} #{uri.host}#{uri.path}") { [ 404, {} ] }
      [ status, data.to_json ]
    end
  end

  setup do
    @token = register["token"]
    @user = User.last
  end

  teardown { Trackers.transport = nil }

  def fake(responses)
    Trackers.transport = FakeTransport.new(responses)
  end

  def connect(source, **attrs)
    Integration.create!(user: @user, source:, token: "secret", **attrs)
  end

  test "connecting a tracker checks the credentials and never returns the token" do
    fake("GET acme.atlassian.net/rest/api/3/myself" => [ 200, { displayName: "Ana" } ])

    put "/api/me/integrations/asana", params: { token: "t" }, headers: auth(@token), as: :json
    assert_response :bad_request
    put "/api/me/integrations/jira", params: { base_url: "https://acme.atlassian.net" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "token is required" }, response.parsed_body)
    put "/api/me/integrations/jira", params: { token: "t" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "Base url is required" }, response.parsed_body)
    put "/api/me/integrations/jira", params: { base_url: "file:///etc", token: "t" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "Base url must be an http(s) URL" }, response.parsed_body)

    put "/api/me/integrations/jira", params: { base_url: "https://acme.atlassian.net/", username: "ana@acme.com", token: " jira-token " },
      headers: auth(@token), as: :json
    assert_response :created
    body = response.parsed_body
    assert_equal [ "jira", "https://acme.atlassian.net", "ana@acme.com", "Ana", true ],
      body.values_at("source", "base_url", "username", "account", "has_token")
    assert_not body.key?("token")
    assert_equal "jira-token", @user.integrations.last.token
    assert_equal "Basic #{Base64.strict_encode64("ana@acme.com:jira-token")}", Trackers.transport.requests.last[:headers]["Authorization"]

    # The saved token is kept when none is sent.
    put "/api/me/integrations/jira", params: { username: "" }, headers: auth(@token), as: :json
    assert_response :bad_request # without an email it's Data Center: /rest/api/2, which isn't faked
    assert_equal "Bearer jira-token", Trackers.transport.requests.last[:headers]["Authorization"]

    get "/api/me/integrations", headers: auth(@token)
    assert_equal [ [ "jira", "ana@acme.com" ] ], response.parsed_body.map { |i| i.values_at("source", "username") }

    delete "/api/me/integrations/jira", headers: auth(@token)
    assert_response :no_content
    delete "/api/me/integrations/jira", headers: auth(@token)
    assert_response :not_found
  end

  test "bad credentials are not saved" do
    fake("GET api.github.com/user" => [ 401, { message: "Bad credentials" } ])
    put "/api/me/integrations/github", params: { token: "nope" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "could not connect to github: access denied (HTTP 401); check the credentials" }, response.parsed_body)
    assert_empty @user.integrations
  end

  test "tasks are loaded from every connected tracker" do
    connect("jira", base_url: "https://acme.atlassian.net", username: "ana@acme.com")
    connect("trello", username: "trello-key")
    connect("openproject", base_url: "https://op.acme.com")
    connect("github")
    connect("gitlab")
    connect("linear")
    fake(
      "GET acme.atlassian.net/rest/api/3/search/jql" => [ 200, { issues: [
        { id: "10001", key: "WEB-12", fields: { summary: "Fix login", status: { name: "In Progress" },
          project: { id: "10000", name: "Website" }, updated: "2026-10-30T10:00:00.000+0100" } }
      ] } ],
      "GET api.trello.com/1/members/me/boards" => [ 200, [
        { id: "b1", name: "Roadmap", lists: [ { id: "l1", name: "Doing" } ] }
      ] ],
      "GET api.trello.com/1/members/me/cards" => [ 200, [
        { id: "c1", idShort: 7, name: "Write docs", idBoard: "b1", idList: "l1", shortUrl: "https://trello.com/c/c1",
          dateLastActivity: "2026-10-29T08:00:00.000Z" },
        { id: "c2", idShort: 8, name: "On a closed board", idBoard: "gone", idList: "x", dateLastActivity: "2026-10-31T08:00:00.000Z" }
      ] ],
      "GET op.acme.com/api/v3/work_packages" => [ 200, { _embedded: { elements: [
        { id: 42, subject: "Plan release", updatedAt: "2026-10-28T09:00:00Z",
          _links: { status: { title: "New" }, project: { href: "/api/v3/projects/5", title: "Ops" } } }
      ] } } ],
      "GET api.github.com/issues" => [ 200, [
        { id: 1, number: 3, title: "Crash on start", state: "open", html_url: "https://github.com/acme/app/issues/3",
          repository: { full_name: "acme/app" }, updated_at: "2026-10-31T12:00:00Z" },
        { id: 2, number: 4, title: "A pull request", pull_request: {}, updated_at: "2026-10-31T13:00:00Z" }
      ] ],
      "GET gitlab.com/api/v4/issues" => [ 500, {} ],
      "POST api.linear.app/graphql" => [ 200, { data: { viewer: { assignedIssues: { nodes: [
        { id: "lin1", identifier: "ENG-5", title: "Speed up CI", url: "https://linear.app/acme/issue/ENG-5",
          updatedAt: "2026-10-27T00:00:00.000Z", state: { name: "Todo" }, team: { name: "Engineering" } }
      ] } } } } ]
    )

    get "/api/tasks", headers: auth(@token)
    assert_response :ok
    body = response.parsed_body
    assert_equal [ { "source" => "gitlab", "error" => "HTTP 500" } ], body["errors"]
    assert_equal [ "github #3", "jira WEB-12", "trello #7", "openproject #42", "linear ENG-5" ],
      body["tasks"].map { |t| "#{t["source"]} #{t["key"]}" }
    assert_equal({ "source" => "jira", "id" => "10001", "key" => "WEB-12", "title" => "Fix login", "status" => "In Progress",
      "project" => "Website", "project_id" => "10000", "url" => "https://acme.atlassian.net/browse/WEB-12", "updated_at" => "2026-10-30T09:00:00Z" },
      body["tasks"][1])
    assert_equal [ "Doing", "Roadmap" ], body["tasks"][2].values_at("status", "project")
    assert_equal [ "https://op.acme.com/work_packages/42", "5" ], body["tasks"][3].values_at("url", "project_id")
    assert_equal "b1", body["tasks"][2]["project_id"]

    requests = Trackers.transport.requests
    assert_equal %(OAuth oauth_consumer_key="trello-key", oauth_token="secret"),
      requests.find { |r| r[:uri].host == "api.trello.com" }[:headers]["Authorization"]
    assert_equal "secret", requests.find { |r| r[:uri].host == "api.linear.app" }[:headers]["Authorization"]
    assert_equal({ "first" => 100 }, requests.find { |r| r[:uri].host == "api.linear.app" }[:body]["variables"])

    get "/api/tasks", params: { source: "linear" }, headers: auth(@token)
    assert_equal [ "ENG-5" ], response.parsed_body["tasks"].map { |t| t["key"] }
  end

  test "without connected trackers there are no tasks" do
    get "/api/tasks", headers: auth(@token)
    assert_equal({ "tasks" => [], "errors" => [] }, response.parsed_body)
  end

  test "a tracker's projects are listed to link pulse projects to" do
    connect("jira", base_url: "https://acme.atlassian.net", username: "ana@acme.com")
    connect("github")
    fake(
      "GET acme.atlassian.net/rest/api/3/project/search" => [ 200, { values: [
        { id: "10001", key: "WEB", name: "website" },
        { id: "10000", key: "API", name: "Billing API" }
      ] } ],
      "GET api.github.com/user/repos" => [ 401, {} ]
    )

    get "/api/me/integrations/jira/projects", headers: auth(@token)
    assert_response :ok
    assert_equal [ { "id" => "10000", "name" => "Billing API (API)" }, { "id" => "10001", "name" => "website (WEB)" } ],
      response.parsed_body

    get "/api/me/integrations/github/projects", headers: auth(@token)
    assert_equal({ "error" => "could not load github projects: access denied (HTTP 401); check the credentials" },
      response.parsed_body)
    get "/api/me/integrations/linear/projects", headers: auth(@token)
    assert_response :not_found
  end
end
