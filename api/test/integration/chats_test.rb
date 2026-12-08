require "test_helper"

class ChatsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @tmp = Dir.mktmpdir("pulse-chats-test")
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

  def start_chat(message, token: @token)
    post "/api/chats", params: { project_id: @project.id, message: }, headers: auth(token), as: :json
    response.parsed_body
  end

  def say(chat_id, message)
    post "/api/chats/#{chat_id}/messages", params: { message: }, headers: auth(@token), as: :json
    response.parsed_body
  end

  test "chats with the agent, resuming the conversation, and keeps it" do
    chat = start_chat("  What does this project do?\nDetails please ")
    assert_response :created
    assert_equal "What does this project do?", chat["title"]
    assert_equal "claude_code", chat["provider"]
    assert_equal false, chat["replying"]
    assert_equal [ [ "user", "completed", "What does this project do?\nDetails please" ], [ "assistant", "completed", "nothing to do" ] ],
      chat["messages"].map { |m| m.values_at("role", "status", "content") }
    first_session = chat["session_id"]
    assert first_session
    assert_empty sh(@project.dir.to_s, "status", "--porcelain"), "nothing changed in the clone"
    assert_equal 0, AgentRun.count, "no run"

    chat = say(chat["id"], "and then?")
    assert_response :created
    assert_equal 4, chat["messages"].size
    assert_equal "resumed #{first_session}\nnothing to do", chat["messages"].last["content"]
    refute_equal first_session, chat["session_id"]

    # Later: listed, and shown with every message.
    get "/api/chats", headers: auth(@token)
    assert_equal [ chat["id"] ], response.parsed_body.map { |c| c["id"] }
    assert_nil response.parsed_body.first["messages"]
    get "/api/chats/#{chat["id"]}", headers: auth(@token)
    assert_equal 4, response.parsed_body["messages"].size

    patch "/api/chats/#{chat["id"]}", params: { title: " About the project " }, headers: auth(@token), as: :json
    assert_equal "About the project", response.parsed_body["title"]
    patch "/api/chats/#{chat["id"]}", params: { title: " " }, headers: auth(@token), as: :json
    assert_response :bad_request

    delete "/api/chats/#{chat["id"]}", headers: auth(@token)
    assert_response :no_content
    assert_equal 0, ChatMessage.count
  end

  test "a failed reply keeps the conversation to resume, and a lost one starts again with the messages as text" do
    chat = start_chat("hello")
    session = chat["session_id"]

    chat = say(chat["id"], "fail")
    reply = chat["messages"].last
    assert_equal "failed", reply["status"]
    assert_match(/exited with exit status: 3: boom/, reply["error"])
    assert_equal session, chat["session_id"], "the failed reply's session isn't resumed"

    FileUtils.rm_rf(@project.dir.join(".git", "fake-sessions"))
    chat = say(chat["id"], "still there?")
    assert_equal [ "completed", "nothing to do" ], chat["messages"].last.values_at("status", "content")
    prompt = ChatResponder.build_prompt(Chat.find(chat["id"]), ChatMessage.new(role: "user", content: "next"),
      Chat.find(chat["id"]).messages.completed.to_a)
    assert_match(/## Developer\nhello\n\n## You\nnothing to do\n/, prompt)
    assert prompt.end_with?("## New message\nnext")
  end

  test "one reply at a time, which can be stopped" do
    chat = Chat.create!(user: @user, project: @project, title: "t", provider: "claude_code")
    chat.messages.create!(role: "user", content: "hi")
    chat.messages.create!(role: "assistant", status: "pending")

    say(chat.id, "hello?")
    assert_response :conflict
    delete "/api/chats/#{chat.id}", headers: auth(@token)
    assert_response :conflict

    post "/api/chats/#{chat.id}/cancel", headers: auth(@token)
    assert_response :accepted
    assert_equal "cancelled", response.parsed_body["messages"].last["status"]
    say(chat.id, "hello?")
    assert_response :created
  end

  test "only its user sees a chat" do
    chat = start_chat("hello")
    other = register(email: "bo@example.com")["token"]

    get "/api/chats/#{chat["id"]}", headers: auth(other)
    assert_response :not_found
    get "/api/chats", headers: auth(other)
    assert_empty response.parsed_body
    start_chat("hello", token: other)
    assert_response :bad_request, "can't chat about a project they can't see"
  end

  test "a general chat is about no project" do
    post "/api/chats", params: { message: "What is a monad?" }, headers: auth(@token), as: :json
    assert_response :created
    chat = response.parsed_body
    assert_nil chat["project_id"]
    assert_equal [ "completed", "nothing to do" ], chat["messages"].last.values_at("status", "content")
    first_session = chat["session_id"]
    assert first_session

    chat = say(chat["id"], "and then?")
    assert_equal "resumed #{first_session}\nnothing to do", chat["messages"].last["content"]
    prompt = ChatResponder.build_prompt(Chat.find(chat["id"]), ChatMessage.new(role: "user", content: "next"))
    assert prompt.start_with?(ChatResponder::GENERAL_INSTRUCTIONS)
    refute_match(/Project:/, prompt)

    start_chat("about the repo")
    get "/api/chats", params: { project_id: "general" }, headers: auth(@token)
    assert_equal [ chat["id"] ], response.parsed_body.map { |c| c["id"] }
    get "/api/chats", headers: auth(@token)
    assert_equal 2, response.parsed_body.size
  ensure
    workspace = Chat.new(user_id: @user.id).workspace
    FileUtils.rm_rf(workspace.dir)
    FileUtils.rm_rf(Sandbox.home_for(workspace))
  end

  test "needs a message and a cloned project" do
    start_chat(" ")
    assert_response :bad_request
    @project.update!(status: "cloning")
    start_chat("hello")
    assert_response :conflict
  end
end
