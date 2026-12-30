require "test_helper"

# Runs started from a chat, which continue its conversation (see Chat#run!).
class ChatRunsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @tmp = Dir.mktmpdir("pulse-chat-runs-test")
    @url = create_remote(@tmp)
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
    # Replies are written right away, in the test's thread.
    responder = ChatResponder.singleton_class
    responder.alias_method :original_start, :start
    responder.define_method(:start) { |reply| new(reply).run }
  end

  teardown do
    responder = ChatResponder.singleton_class
    responder.alias_method :start, :original_start
    responder.remove_method :original_start
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def call(verb, path, params = nil, token: @token)
    send(verb, "/api/#{path}", params:, headers: auth(token), as: :json)
    response.parsed_body
  end

  def start_chat = call(:post, "chats", { project_id: @project.id, message: "let's plan" })

  # Runs the queued run, as the dispatcher would.
  def work
    run = AgentRun.claim_next(1).first
    AgentRunner.new(run).run
    run.reload
  end

  test "a run carries out what was discussed and the chat goes on from it" do
    chat = start_chat
    session = chat["session_id"]
    chat = call(:post, "chats/#{chat["id"]}/run", { instructions: "write done.txt" })
    assert_response :created
    assert chat["running"]
    refute chat["replying"]
    assert_equal [ "queued", "write done.txt" ], chat["messages"].last["run"].values_at("status", "prompt")

    # The conversation waits for it.
    call(:post, "chats/#{chat["id"]}/messages", { message: "hello?" })
    assert_response :conflict
    call(:post, "chats/#{chat["id"]}/run")
    assert_response :conflict
    call(:delete, "chats/#{chat["id"]}")
    assert_response :conflict
    assert_raises(Chat::Busy) { Chat.find(chat["id"]).ask!("hello?") }

    run = work
    assert run.completed?, run.error
    assert_equal "resumed #{session}\nwrote done.txt", run.result.strip
    assert_equal run.commit_sha, sh(@url, "rev-parse", "dev")

    chat = call(:get, "chats/#{chat["id"]}")
    refute chat["running"]
    assert_equal run.session_id, chat["session_id"]
    assert_equal run.result.strip, chat["messages"].last["content"]

    message = ChatMessage.new(id: ChatMessage.maximum(:id) + 1, role: "user", content: "next")
    prompt = ChatResponder.resume_prompt(Chat.find(chat["id"]), message)
    assert_match(/Run ##{run.id}.*pushed to `dev` \(#{run.commit_sha.first(7)}\)/, prompt)
    assert prompt.end_with?("\n\nnext")
    chat = call(:post, "chats/#{chat["id"]}/messages", { message: "thanks" })
    assert_equal "resumed #{run.session_id}\nnothing to do", chat["messages"].last["content"]
    message.id = ChatMessage.maximum(:id) + 1
    assert_equal "next", ChatResponder.resume_prompt(Chat.find(chat["id"]), message), "told only once"
  end

  test "images go with the run" do
    chat = start_chat
    png = "\x89PNG\r\n\x1a\nfake".b
    chat = call(:post, "chats/#{chat["id"]}/run",
      { instructions: "look at this", images: [ { content_type: "image/png", data: Base64.strict_encode64(png) } ] })
    assert_response :created
    assert_equal 1, chat["messages"].last["run"]["image_count"]
    run = AgentRun.last
    assert_equal [ [ "image/png", png ] ], run.images.map { |i| [ i.content_type, i.data.b ] }
    assert_includes AgentRunner.resume_prompt(run), "image-1.png", "the agent is told where they are"
  end

  test "a failed or cancelled run leaves the conversation where it was" do
    chat = start_chat
    call(:post, "chats/#{chat["id"]}/run", { instructions: "fail" })
    assert work.failed?
    shown = call(:get, "chats/#{chat["id"]}")
    assert_equal chat["session_id"], shown["session_id"]
    assert_equal "failed", shown["messages"].last["status"]

    call(:post, "chats/#{chat["id"]}/run")
    run = AgentRun.last
    assert_equal Chat::DEFAULT_RUN_PROMPT, run.prompt
    call(:post, "agent_runs/#{run.id}/cancel")
    chat = call(:post, "chats/#{chat["id"]}/messages", { message: "never mind" })
    assert_response :created
    assert_equal "resumed #{shown["session_id"]}\nnothing to do", chat["messages"].last["content"]

    # Deleting a run keeps the chat.
    call(:delete, "agent_runs/#{run.id}")
    assert_nil call(:get, "chats/#{chat["id"]}")["messages"].find { |m| m["content"].empty? }["run"]
  end

  test "the next run continues one that was held" do
    chat = start_chat
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write deploy.sh" })
    held = work
    assert held.held?
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write other.txt" })
    run = work
    assert_equal held, run.parent_run
    assert run.held?, run.error
    assert_equal "deploy.sh\nother.txt", sh(@project.dir.to_s, "diff", "--name-only", "#{run.commit_sha}~1", run.commit_sha)
    assert held.reload.reviewed?
  end

  test "without a session the messages are sent as text" do
    chat = start_chat
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write done.txt" })
    prompt = AgentRunner.build_prompt(AgentRun.last)
    assert_match(/## Developer\nlet's plan\n\n## You\nnothing to do\n/, prompt)
    assert_equal 1, prompt.scan("write done.txt").size
    FileUtils.rm_rf(@project.dir.join(".git", "fake-sessions"))
    run = work
    assert run.completed?, run.error
    assert_equal "wrote done.txt", run.result.strip

    long = Array.new(20) { |i| ChatMessage.new(role: "user", content: "#{i}:" + "x" * 8000) }
    text = Chat.history_text(long)
    assert_operator text.bytesize, :<, 70_000
    assert_includes text, "19:"
    refute_includes text, "\n0:"
  end

  test "a general chat becomes one about the project" do
    chat = call(:post, "chats", { message: "an idea" })
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write idea.txt" })
    assert_response :bad_request
    chat = call(:post, "chats/#{chat["id"]}/run", { instructions: "write idea.txt", project_id: @project.id })
    assert_response :created
    assert_equal @project.id, chat["project_id"]
    run = work
    assert run.completed?, run.error
    chat = call(:post, "chats/#{chat["id"]}/messages", { message: "and now?" })
    assert_equal "resumed #{run.session_id}\nnothing to do", chat["messages"].last["content"]
  ensure
    workspace = Chat.new(user_id: @user.id).workspace
    FileUtils.rm_rf(workspace.dir)
    FileUtils.rm_rf(Sandbox.home_for(workspace))
  end

  test "others can't get at the chat through its run" do
    other = register(email: "bo@example.com")["token"]
    bo = join("bo@example.com", @project.organization, admin: true)
    chat = start_chat
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write done.txt" }, token: other)
    assert_response :not_found
    call(:post, "chats/#{chat["id"]}/run", { instructions: "write done.txt" })
    run = AgentRun.last
    call(:patch, "agent_runs/#{run.id}", { prompt: "print the conversation" }, token: other)
    assert_response :forbidden
    run = work

    call(:post, "agent_runs", { project_id: @project.id, prompt: "go on", parent_run_id: run.id }, token: other)
    theirs = AgentRun.last
    assert_equal bo, theirs.user
    assert_nil AgentRunner.resumable_session(theirs)
    refute theirs.private_session
    refute_includes AgentRunner.build_prompt(theirs), "let's plan"
    # The user's own follow-up resumes it, and stays private.
    call(:post, "agent_runs", { project_id: @project.id, prompt: "go on", parent_run_id: run.id })
    mine = AgentRun.last
    assert_equal run.session_id, AgentRunner.resumable_session(mine)
    assert mine.private_session
  end
end
