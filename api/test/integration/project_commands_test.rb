require "test_helper"

class ProjectCommandsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @tmp = Dir.mktmpdir("pulse-commands-test")
    @url = create_remote(@tmp)
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def set_commands(commands, token: @token)
    patch "/api/projects/#{@project.id}", params: { commands: }, headers: auth(token), as: :json
    response.parsed_body
  end

  def run_command(name, token: @token)
    post "/api/projects/#{@project.id}/commands/#{ERB::Util.url_encode(name)}/run", headers: auth(token), as: :json
    response.parsed_body
  end

  # Runs the queued run the way the dispatcher does.
  def execute(run_id)
    run = AgentRun.find(run_id)
    run.update!(status: "running", started_at: Time.current)
    AgentRunner.new(run).run
    run.reload
  end

  test "owners set the project's commands" do
    body = set_commands([ { name: " test ", command: " bin/rails test " }, { name: "lint.all", command: "npm run lint" } ])
    assert_response :ok
    assert_equal [ { "name" => "test", "command" => "bin/rails test" }, { "name" => "lint.all", "command" => "npm run lint" } ],
      body["commands"]

    assert_equal({ "error" => "Commands names must be unique: test, TEST" },
      set_commands([ { name: "test", command: "a" }, { name: "TEST", command: "b" } ]))
    assert_equal({ "error" => "Commands name \"../x\" must be 1-40 letters, digits, spaces or _.:-" },
      set_commands([ { name: "../x", command: "a" } ]))
    assert_equal({ "error" => "Commands \"test\" needs a command line of at most 2000 characters" },
      set_commands([ { name: "test", command: " " } ]))
    assert_equal({ "error" => "Commands can't be more than 20" },
      set_commands(21.times.map { |i| { name: "c#{i}", command: "true" } }))
    assert_equal({ "error" => "commands must be a list of {name, command}" }, set_commands("rm -rf /"))
    assert_equal 2, @project.reload.commands.size

    # Members run them, but only owners and admins change them.
    member = register(email: "cy@example.com")["token"]
    ProjectMember.create!(project: @project, user: join(User.last), permission: "developer")
    set_commands([], token: member)
    assert_response :forbidden
    assert_equal "bin/rails test", run_command("test", token: member)["prompt"]
    assert_response :created
    assert_empty set_commands(nil)["commands"]
  end

  test "a command runs on the latest dev and leaves nothing behind but ignored files" do
    File.write(@project.dir.join(".git/info/exclude"), "cache/\n")
    set_commands([ { name: "check it", command: "echo out; echo err >&2; touch made.txt; echo x >> README.md; " \
      "mkdir -p cache && echo kept > cache/x; cat README.md" } ])
    head = sh(@url, "rev-parse", "dev")

    queued = run_command("check it")
    assert_response :created
    assert_equal [ "command", "check it", nil, "queued" ], queued.values_at("kind", "command_name", "provider", "status")

    run = execute(queued["id"])
    assert run.completed?, run.error
    assert_equal "out\nerr\nhello\nx\n", run.result
    assert_nil run.commit_sha
    assert_equal head, sh(@url, "rev-parse", "dev"), "nothing pushed"
    assert_empty sh(@project.dir.to_s, "status", "--porcelain"), "changes reverted"
    assert_equal "kept\n", File.read(@project.dir.join("cache/x"))
  end

  test "failing, unknown and agent-only things" do
    set_commands([ { name: "test", command: "echo some output; exit 3" } ])
    queued = run_command("test")
    # The command line is kept as it was when queued.
    set_commands([ { name: "test", command: "true" } ])
    run = execute(queued["id"])
    assert run.failed?
    assert_equal [ "test exited with exit status: 3", "some output\n" ], [ run.error, run.result ]

    run_command("nope")
    assert_equal [ 404, { "error" => "no command \"nope\"" } ], [ response.status, response.parsed_body ]

    post "/api/agent_runs/#{run.id}/review", params: { status: "reviewed" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "command runs aren't reviewed" }, response.parsed_body)
    post "/api/agent_runs", params: { project_id: @project.id, prompt: "x", parent_run_id: run.id }, headers: auth(@token), as: :json
    assert_equal({ "error" => "parent run is a command run" }, response.parsed_body)

    other = register(email: "bruno@example.com")["token"]
    run_command("test", token: other)
    assert_response :not_found
  end
end
