require "test_helper"

class ProjectFilesTest < ActionDispatch::IntegrationTest
  setup do
    @token = register["token"]
    @user = User.last
    @tmp = Dir.mktmpdir("pulse-files-test")
    @url = create_remote(@tmp)

    work = File.join(@tmp, "work")
    sh(@tmp, "clone", "-q", "--branch", "dev", @url, work)
    @first = sh(work, "rev-parse", "HEAD")
    FileUtils.mkdir_p(File.join(work, "src/lib"))
    File.write(File.join(work, "src/lib/app.rb"), "puts 'olá'\n")
    File.write(File.join(work, "src/Zeta.txt"), "z\n")
    File.write(File.join(work, "src/alpha.txt"), "a\n")
    File.binwrite(File.join(work, "logo.png"), "\x89PNG\x00\x01".b)
    File.write(File.join(work, "big.log"), "x" * (ProjectFiles::MAX_FILE_BYTES + 1))
    File.symlink("/etc/passwd", File.join(work, "passwd"))
    sh(work, "add", "-A")
    sh(work, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "files")
    sh(work, "push", "-q", "origin", "dev")

    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error
    @head = sh(@project.dir.to_s, "rev-parse", "origin/dev")
  end

  teardown do
    FileUtils.rm_rf(@project.dir) if @project
    FileUtils.rm_rf(@tmp)
  end

  def tree(path = nil, ref: nil, token: @token)
    get "/api/projects/#{@project.id}/tree", params: { path:, ref: }.compact, headers: auth(token)
    response.parsed_body
  end

  def file(path, ref: nil)
    get "/api/projects/#{@project.id}/file", params: { path:, ref: }.compact, headers: auth(@token)
    response.parsed_body
  end

  test "lists directories, directories first" do
    root = tree
    assert_response :ok
    assert_equal [ @head, "" ], root.values_at("sha", "path")
    assert_equal [ %w[src dir], %w[big.log file], %w[logo.png file], %w[passwd symlink], %w[README.md file] ],
      root["entries"].map { |e| e.values_at("name", "type") }
    assert_equal({ "name" => "README.md", "path" => "README.md", "type" => "file", "size" => 6 }, root["entries"].last)

    assert_equal [ [ "lib", "src/lib", "dir" ], [ "alpha.txt", "src/alpha.txt", "file" ], [ "Zeta.txt", "src/Zeta.txt", "file" ] ],
      tree("/src/")["entries"].map { |e| e.values_at("name", "path", "type") }
  end

  test "opens files" do
    assert_equal({ "sha" => @head, "path" => "src/lib/app.rb", "type" => "file", "size" => 12, "binary" => false,
      "too_large" => false, "content" => "puts 'olá'\n" }, file("src/lib/app.rb"))
    assert_equal [ true, nil ], file("logo.png").values_at("binary", "content")
    assert_equal [ true, nil, ProjectFiles::MAX_FILE_BYTES + 1 ], file("big.log").values_at("too_large", "content", "size")
    # A symlink shows where it points, not what's there.
    assert_equal [ "symlink", "/etc/passwd" ], file("passwd").values_at("type", "content")
  end

  test "only committed files, at a commit if asked" do
    File.write(File.join(@project.dir, "leftover.txt"), "not committed")
    get "/api/projects/#{@project.id}/file", params: { path: "leftover.txt" }, headers: auth(@token)
    assert_response :not_found

    old = tree(ref: @first)
    assert_equal [ @first, [ "README.md" ] ], [ old["sha"], old["entries"].pluck("name") ]
    assert_equal @first, tree(ref: @first[0, 7])["sha"]
    assert_equal({ "error" => "commit #{"0" * 40} not found" }, tree(ref: "0" * 40))
    assert_equal({ "error" => "not a commit SHA: HEAD~1" }, tree(ref: "HEAD~1"))
  end

  test "paths can't leave the repository" do
    [ "../", "src/../..", "src//lib", "./src" ].each do |path|
      assert_equal({ "error" => "invalid path" }, tree(path), path)
      assert_response :not_found
    end
    assert_equal({ "error" => "no directory \"README.md\"" }, tree("README.md"))
    assert_equal({ "error" => "no file \"src\"" }, file("src"))
    assert_equal({ "error" => "no file \"nope.txt\"" }, file("nope.txt"))
  end

  test "only for people who can see the project" do
    other = register(email: "bruno@example.com")["token"]
    tree(token: other)
    assert_response :not_found

    @project.update_column(:status, "cloning")
    tree
    assert_response :conflict
  end
end
