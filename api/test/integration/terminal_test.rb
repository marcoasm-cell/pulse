require "test_helper"
require "puma"
require "puma/server"

class TerminalTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @admin = User.last
    @tmp = Dir.mktmpdir("pulse-terminal-test")
    @url = create_remote(@tmp)
    @project = Project.create!(user: @admin, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    @server&.stop(true)
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def open_terminal(token = @token)
    post "/api/projects/#{@project.id}/terminal", headers: auth(token), as: :json
    response.parsed_body
  end

  def wait_for(timeout = 10)
    deadline = Time.current + timeout
    sleep 0.05 until yield || Time.current > deadline
    assert yield, "timed out"
  end

  test "a terminal holds the project's run slot" do
    body = open_terminal
    assert_response :created
    assert_equal [ "terminal", "running", @admin.id ], body["run"].values_at("kind", "status", "user_id")
    assert_match(/\A[\w-]{40,}\z/, body["ticket"])

    open_terminal
    assert_equal [ 409, "project has a run in progress; wait for it or cancel it first" ],
      [ response.status, response.parsed_body["error"] ]
    AgentRun.create!(user: @admin, project: @project, prompt: "x", provider: "claude_code")
    assert_empty AgentRun.claim_next(5), "no run starts while the terminal is open"

    # A ticket is good once.
    run = TerminalSession.take(body["ticket"])
    assert_equal body["run"]["id"], run.id
    assert_nil TerminalSession.take(body["ticket"])
  end

  test "without the sandbox only server admins open one; never on other people's projects" do
    member = register(email: "cy@example.com")["token"]
    # Even an admin of the project's organization.
    ProjectMember.create!(project: @project, user: join(User.last, admin: true), permission: "developer")
    assert_equal({ "error" => "the terminal needs the sandbox ([sandbox] in the config); without it only server admins can open one" },
      open_terminal(member))
    assert_response :forbidden

    other = register(email: "bruno@example.com")["token"]
    open_terminal(other)
    assert_response :not_found
  end

  test "an unused ticket gives the slot back" do
    run, ticket = TerminalSession.open(@project, @admin)
    TerminalSession.expire(ticket)
    assert_equal [ "cancelled", "the terminal never connected" ], [ run.reload.status, run.error ]
    assert_nil TerminalSession.take(ticket)
  end

  test "a shell over a WebSocket, on the latest dev, keeping nothing" do
    @server = Puma::Server.new(Rails.application, nil, min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null)
    port = @server.add_tcp_listener("127.0.0.1", 0).addr[1]
    @server.run

    ticket = open_terminal["ticket"]
    socket = TCPSocket.new("127.0.0.1", port)
    client = Struct.new(:url, :socket) { def write(data) = socket.write(data) }
      .new("ws://127.0.0.1:#{port}/api/terminal/#{ticket}", socket)
    driver = WebSocket::Driver.client(client)
    output = +""
    exit_message = nil
    # The shell's output comes in binary frames, the end in a text one.
    driver.on(:message) do |e|
      if e.data.is_a?(Array) then output << e.data.pack("C*")
      elsif e.data.encoding == Encoding::BINARY then output << e.data
      else exit_message = JSON.parse(e.data)
      end
    end
    driver.start
    reader = Thread.new do
      loop { driver.parse(socket.readpartial(4096)) }
    rescue IOError, SystemCallError
      nil
    end

    driver.text({ t: "r", c: 100, r: 30 }.to_json)
    driver.text({ t: "i", d: "stty size; echo made > made.txt; cat README.md\n" }.to_json)
    wait_for { output.include?("30 100") && output.include?("hello") }
    assert File.exist?(@project.dir.join("made.txt"))

    driver.text({ t: "i", d: "exit\n" }.to_json)
    wait_for { exit_message }
    assert_equal({ "t" => "exit", "status" => "completed", "error" => nil }, exit_message)
    run = AgentRun.terminal.last
    assert_equal [ "completed", nil ], [ run.status, run.process_id ]
    assert_not File.exist?(@project.dir.join("made.txt")), "changes thrown away"

    # Used tickets don't open anything.
    get "/api/terminal/#{ticket}"
    assert_response 426
  ensure
    socket&.close
    reader&.join(2)
  end
end
