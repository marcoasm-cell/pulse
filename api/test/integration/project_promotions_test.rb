require "test_helper"

class ProjectPromotionsTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @tmp = Dir.mktmpdir("pulse-promote-test")
    @url = create_remote(@tmp)
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def promote(to, from: nil, token: @token)
    post "/api/projects/#{@project.id}/promote", params: { to:, from: }.compact, headers: auth(token), as: :json
    response.parsed_body
  end

  # Queues the promotion and runs it the way the dispatcher does.
  def promote!(to, from: nil)
    queued = promote(to, from:)
    assert_response :created
    run = AgentRun.find(queued["id"])
    run.update!(status: "running", started_at: Time.current)
    AgentRunner.new(run).run
    run.reload
  end

  # Pushes a commit changing `file` to `branch` of the remote, as someone else.
  def commit_on(branch, file, content)
    work = File.join(@tmp, "work")
    sh(@tmp, "clone", "-q", @url, work) unless File.exist?(work)
    sh(work, "fetch", "-q", "origin")
    sh(work, "checkout", "-q", "-B", branch, "origin/#{branch}")
    File.write(File.join(work, file), content)
    sh(work, "add", ".")
    sh(work, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "change #{file} on #{branch}")
    sh(work, "push", "-q", "origin", branch)
    sh(work, "rev-parse", "HEAD")
  end

  def assert_back_on_dev
    assert_equal "dev", sh(@project.dir.to_s, "rev-parse", "--abbrev-ref", "HEAD")
    assert_empty sh(@project.dir.to_s, "status", "--porcelain")
  end

  test "dev to staging creates staging, then fast-forwards it" do
    dev = commit_on("dev", "a.txt", "a\n")
    queued = promote("staging")
    assert_response :created
    assert_equal [ "promote", "dev", "staging", "Promote dev to staging", nil, "queued" ],
      queued.values_at("kind", "source_branch", "target_branch", "prompt", "provider", "status")

    run = execute(queued["id"])
    assert run.completed?, run.error
    assert_equal dev, sh(@url, "rev-parse", "staging")
    assert_match(/\ACreated staging from dev at #{dev.first(7)}\.\n\n#{dev.first(7)} change a.txt on dev\n/, run.result)
    assert_nil run.commit_sha

    later = commit_on("dev", "b.txt", "b\n")
    run = promote!("staging")
    assert run.completed?, run.error
    assert_equal later, sh(@url, "rev-parse", "staging")
    assert_equal "Fast-forwarded staging to dev: #{dev.first(7)} → #{later.first(7)}.\n\n" \
      "#{later.first(7)} change b.txt on dev\n", run.result

    run = promote!("staging")
    assert run.completed?, run.error
    assert_equal "staging already has everything on dev (#{later.first(7)}); nothing to promote.\n", run.result
    assert_back_on_dev
  end

  test "promoting to main merges when main has moved on, authored by the git token's owner" do
    hotfix = commit_on("main", "hotfix.txt", "fix\n")
    dev = commit_on("dev", "feature.txt", "new\n")
    run = promote!("main", from: "dev")
    assert run.completed?, run.error

    main = sh(@url, "rev-parse", "main")
    assert_equal "#{hotfix} #{dev}", sh(@url, "log", "-1", "--format=%P", main)
    assert_equal "Promote dev to main\n\nPulse run ##{run.id}", sh(@url, "log", "-1", "--format=%B", main)
    assert_equal "Pulse <pulse@test>|Pulse <pulse@test>", sh(@url, "log", "-1", "--format=%an <%ae>|%cn <%ce>", main)
    assert_match(/\AMerged dev into main: #{hotfix.first(7)} → #{main.first(7)}\.\n\n#{main.first(7)} Promote dev to main\n/,
      run.result)
    assert_includes run.result, "#{dev.first(7)} change feature.txt on dev"
    assert_equal dev, sh(@url, "rev-parse", "dev"), "dev untouched"
    assert_back_on_dev
  end

  test "conflicts fail without pushing anything" do
    main = commit_on("main", "README.md", "main's\n")
    commit_on("dev", "README.md", "dev's\n")
    run = promote!("main", from: "dev")

    assert run.failed?
    assert_equal "merging dev into main conflicts in README.md; resolve it on dev and promote again", run.error
    assert_equal main, sh(@url, "rev-parse", "main")
    assert_back_on_dev
  end

  test "main is promoted from staging by default, which must exist" do
    run = promote!("main")
    assert run.failed?
    assert_equal "origin has no 'staging' branch", run.error
    assert_back_on_dev

    dev = commit_on("dev", "a.txt", "a\n")
    assert promote!("staging").completed?
    run = promote!("main")
    assert run.completed?, run.error
    assert_equal [ "staging", dev ], [ run.source_branch, sh(@url, "rev-parse", "main") ]
  end

  test "who can promote what" do
    assert_equal({ "error" => "to must be one of: staging, main" }, promote("dev"))
    assert_equal({ "error" => "staging can be promoted from dev, not main" }, promote("staging", from: "main"))
    assert_equal({ "error" => "main can be promoted from staging or dev, not main" }, promote("main", from: "main"))

    member = register(email: "cy@example.com")["token"]
    ProjectMember.create!(project: @project, user: join(User.last), permission: "developer")
    promote("staging", token: member)
    assert_response :created
    assert_equal({ "error" => "only the owner or an admin can promote to main" }, promote("main", token: member))
    assert_response :forbidden

    other = register(email: "bruno@example.com")["token"]
    promote("staging", token: other)
    assert_response :not_found

    @project.update!(status: "cloning")
    assert_equal({ "error" => "project is cloning; its repository isn't cloned" }, promote("staging"))

    run = AgentRun.promote.first
    post "/api/agent_runs/#{run.id}/review", params: { status: "reviewed" }, headers: auth(@token), as: :json
    assert_equal({ "error" => "promote runs aren't reviewed" }, response.parsed_body)
  end

  private
    def execute(run_id)
      run = AgentRun.find(run_id)
      run.update!(status: "running", started_at: Time.current)
      AgentRunner.new(run).run
      run.reload
    end
end
