require "test_helper"
require "net/http"
require "puma"
require "puma/server"

# Live apps on <slug>.live.test (see test/pulse.toml), served by test/live_server.rb.
class LiveAppsTest < ActionDispatch::IntegrationTest
  SERVER = File.expand_path("../live_server.rb", __dir__)

  setup do
    @token = register["token"]
    @admin = User.last
    @tmp = Dir.mktmpdir("pulse-live-test")
    @url = create_remote(@tmp)
    @project = Project.create!(user: @admin, name: "Repo", repo_url: @url, repo_name: "Repo_#{SecureRandom.hex(4)}.web")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
    @live = Pulse.settings.live
  end

  teardown do
    LiveApps.stop_all
    Pulse.settings.instance_variable_set(:@live, @live)
    @server&.stop(true)
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(LiveApps.dir_for(@project))
    FileUtils.rm_rf(@tmp)
  end

  def update(token: @token, **params)
    patch "/api/projects/#{@project.id}", params:, headers: auth(token), as: :json
    response.parsed_body
  end

  def start(token: @token)
    post "/api/projects/#{@project.id}/live", headers: auth(token), as: :json
    response.parsed_body
  end

  def state
    get "/api/projects/#{@project.id}/live", headers: auth(@token), as: :json
    response.parsed_body
  end

  def wait_for(timeout = 15)
    deadline = Time.current + timeout
    sleep 0.05 until yield || Time.current > deadline
    assert yield, "timed out"
  end

  def wait_for_status(status)
    wait_for { @project.reload.live_app&.status == status }
  end

  def serve
    @server = Puma::Server.new(Rails.application, nil, min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null)
    @port = @server.add_tcp_listener("127.0.0.1", 0).addr[1]
    @server.run
  end

  # A request to the app's host through Pulse.
  def request(method, path, cookie: nil, body: nil, host: @project.live_app.host)
    Net::HTTP.start("127.0.0.1", @port) do |http|
      req = Net::HTTP.const_get(method.to_s.capitalize).new(path, { "Host" => host, "Cookie" => cookie }.compact)
      req.body = body if body
      http.request(req)
    end
  end

  # The app's cookie, as the browser gets it by following the open link.
  def login(token: @token)
    post "/api/projects/#{@project.id}/live/open", headers: auth(token), as: :json
    assert_response :ok
    link = URI(response.parsed_body["url"])
    assert_equal [ "http", @project.live_app.host ], [ link.scheme, link.host ]
    res = request(:get, link.request_uri)
    assert_equal [ "302", "/" ], [ res.code, res["location"] ]
    assert_match(/\Apulse_live=[^;]+; path=\/; max-age=43200; httponly; samesite=lax\z/, res["set-cookie"])
    assert_equal "401", request(:get, link.request_uri).code, "a link works once"
    res["set-cookie"].split(";").first
  end

  test "owners set the databases and how the live app starts" do
    body = update(live_setup: " bundle install ", live_start: " bin/rails server -p $PORT ")
    assert_response :ok
    assert_equal [ "bundle install", "bin/rails server -p $PORT", [] ], body.values_at("live_setup", "live_start", "databases")
    assert_nil update(live_setup: "")["live_setup"]

    assert_equal({ "error" => "temporary databases need the sandbox ([sandbox] in the config)" }, update(databases: [ "postgres" ]))
    Pulse.settings.instance_variable_set(:@sandbox, Pulse.settings.sandbox.with(enabled: true))
    begin
      assert_equal [ "mysql", "postgres" ], update(databases: [ "mysql", " postgres", "mysql" ])["databases"]
      assert_equal({ "error" => "Databases can only be postgres or mysql, not sqlite" }, update(databases: [ "sqlite" ]))
      assert_equal [], update(databases: [])["databases"]
    ensure
      Pulse.settings.instance_variable_set(:@sandbox, Pulse.settings.sandbox.with(enabled: false))
    end
  end

  test "it needs a start command, and only server admins start one without the sandbox" do
    assert_equal false, state["configured"]
    assert_equal [ "stopped", "http://repo-#{@project.repo_name[5, 8]}-web.live.test" ], state.values_at("status", "url")
    assert_equal({ "error" => "set the project's live start command first (Edit → Live app)" }, start)
    assert_response :conflict

    update(live_start: "true")
    member = register(email: "cy@example.com")["token"]
    ProjectMember.create!(project: @project, user: join(User.last, admin: true), permission: "developer")
    assert_equal({ "error" => "live apps need the sandbox ([sandbox] in the config); without it only server admins can start one" },
      start(token: member))
    assert_response :forbidden
  end

  test "runs dev behind its host, for the people on the project" do
    serve
    update(live_setup: "echo setting up > setup.txt", live_start: "exec ruby #{SERVER}")
    body = start
    assert_response :accepted
    assert_equal "starting", body["status"]
    wait_for_status("running")
    app = @project.live_app
    assert_equal sh(@url, "rev-parse", "dev"), app.commit_sha
    assert_match(/pulse: setup: echo setting up.*pulse: start: exec ruby.*listening on #{app.port}/m, state["log"])
    assert_equal "setting up\n", LiveApps.dir_for(@project).join("setup.txt").read, "in its own checkout"
    refute @project.dir.join("setup.txt").exist?

    res = request(:get, "/")
    assert_equal "401", res.code
    assert_includes res.body, "Open this app from its project in Pulse"
    assert_equal "404", request(:get, "/", host: "nope.live.test").code
    assert_equal "200", request(:get, "/healthz", host: "127.0.0.1").code, "other hosts are Pulse's"

    cookie = login
    res = request(:post, "/items?page=2", cookie: "#{cookie}; theme=dark", body: "name=x")
    assert_equal "200", res.code
    seen = JSON.parse(res.body)
    assert_equal [ "POST /items?page=2 HTTP/1.1", "name=x" ], seen.values_at("request", "body")
    assert_equal({ "host" => app.host, "cookie" => "theme=dark", "content-length" => "6", "connection" => "close",
      "x-forwarded-host" => app.host, "x-forwarded-proto" => "http" }, seen["headers"].slice(*%w[host cookie content-length
      connection x-forwarded-host x-forwarded-proto]))
    assert_equal({ "PORT" => app.port.to_s, "PULSE_LIVE_URL" => app.url, "PULSE_LIVE_HOST" => app.host }, seen["env"])

    # Upgraded connections (WebSockets) go both ways until closed.
    socket = TCPSocket.new("127.0.0.1", @port)
    socket.write("GET /ws HTTP/1.1\r\nHost: #{app.host}\r\nCookie: #{cookie}\r\nConnection: Upgrade\r\nUpgrade: echo\r\n\r\n")
    assert_equal "HTTP/1.1 101 Switching Protocols\r\n", socket.gets
    socket.gets("\r\n\r\n")
    socket.write("hello")
    assert_equal "HELLO", socket.readpartial(5)
    socket.close

    # Someone who doesn't see the project can't get in, even with a cookie for it.
    other = User.register!(email: "bruno@example.com", name: "Bruno", password: "password123")
    foreign = "#{LiveApps::COOKIE}=#{LiveApps.cookie_value(@project.id, other.id)}"
    assert_equal "401", request(:get, "/", cookie: foreign).code

    delete "/api/projects/#{@project.id}/live", headers: auth(@token), as: :json
    assert_equal [ "stopped", nil, nil ], response.parsed_body.values_at("status", "port", "error")
    assert_equal "503", request(:get, "/", cookie:).code
    assert_match(/listening on .*pulse: stopped\n\z/m, @project.live_app.reload.log)
  end

  test "restarting runs the latest dev" do
    update(live_start: "exec ruby #{SERVER}")
    start
    wait_for_status("running")
    first = @project.live_app.commit_sha

    seed = File.join(@tmp, "seed")
    sh(seed, "fetch", "origin")
    sh(seed, "checkout", "-B", "dev", "origin/dev")
    File.write(File.join(seed, "new.txt"), "new\n")
    sh(seed, "add", ".")
    sh(seed, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "new")
    sh(seed, "push", "origin", "dev")

    start
    assert_response :accepted
    wait_for_status("running")
    refute_equal first, @project.live_app.commit_sha
    assert_equal sh(@url, "rev-parse", "dev"), @project.live_app.commit_sha
  end

  test "an app that fails is recorded with its output" do
    update(live_setup: "echo broken >&2; exit 4", live_start: "exec ruby #{SERVER}")
    start
    wait_for_status("failed")
    app = @project.live_app
    assert_match(/\Aexited before listening on PORT \d+ \(exit status 4\)\z/, app.error)
    assert_match(/broken\npulse: setup failed \(exit status 4\)/, app.log)

    update(live_setup: "", live_start: "exec ruby #{SERVER} exit 0")
    start
    wait_for_status("failed")
    assert_match(/\Aexited before listening on PORT \d+ \(exit status 0\)\z/, @project.live_app.error)
  end

  test "stops after idle_minutes without requests" do
    Pulse.settings.instance_variable_set(:@live, @live.with(idle_minutes: 0.02))
    update(live_start: "exec ruby #{SERVER}")
    start
    wait_for_status("running")
    wait_for_status("stopped")
    assert_equal "stopped after 0.02 minutes without requests", @project.live_app.error
  end

  test "a public app is open to anyone with the address, until it's private again" do
    Pulse.settings.instance_variable_set(:@live, @live.with(idle_minutes: 0.02))
    serve
    assert_equal false, update(live_start: "exec ruby #{SERVER}")["live_public"]
    assert_equal true, update(live_public: true)["live_public"]
    start
    wait_for_status("running")
    assert_equal "200", request(:get, "/").code
    sleep 2.5
    assert @project.reload.live_app.running?, "it isn't stopped for being idle"

    update(live_public: false)
    assert_equal "401", request(:get, "/").code
    wait_for_status("stopped")
  end

  test "public apps that were up start again with Pulse, others don't" do
    update(live_start: "exec ruby #{SERVER}")
    start
    wait_for_status("running")
    LiveApps.stop_all
    wait_for_status("stopped")
    LiveApps.resume_public
    assert @project.reload.live_app.stopped?, "private"

    update(live_public: true)
    LiveApps.resume_public
    wait_for_status("running")
    delete "/api/projects/#{@project.id}/live", headers: auth(@token)
    wait_for_status("stopped")
    LiveApps.resume_public
    assert @project.reload.live_app.stopped?, "someone stopped it"
  end

  test "at most max_apps run at once" do
    Pulse.settings.instance_variable_set(:@live, @live.with(max_apps: 1))
    other = Project.create!(user: @admin, name: "Other", repo_url: @url, repo_name: "other-#{SecureRandom.hex(4)}", status: "ready")
    LiveApp.create!(project: other, slug: LiveApp.slug_for(other), status: "running", port: 1)
    update(live_start: "exec ruby #{SERVER}")
    assert_equal({ "error" => "1 live apps are running already, the most there can be; stop one first" }, start)
    assert_response :conflict
  end

  test "slugs are DNS labels, unique" do
    assert_equal "my-app-web", LiveApp.slug_for(Project.new(id: 1, repo_name: "My__App.web"))
    assert_equal "app", LiveApp.slug_for(Project.new(id: 1, repo_name: "___"))
    other = Project.create!(user: @admin, name: "Other", repo_url: @url, repo_name: "taken-#{SecureRandom.hex(4)}")
    LiveApp.create!(project: other, slug: "taken")
    assert_equal "taken-7", LiveApp.slug_for(Project.new(id: 7, repo_name: "Taken"))
  end

  test "deleting the project stops its app and removes its checkout" do
    update(live_start: "exec ruby #{SERVER}")
    start
    wait_for_status("running")
    assert LiveApps.dir_for(@project).exist?

    delete "/api/projects/#{@project.id}", headers: auth(@token)
    assert_response :no_content
    assert_nil LiveApps.processes[@project.id]
    refute LiveApps.dir_for(@project).exist?
    assert_not LiveApp.exists?(project_id: @project.id)
  end
end
