require "test_helper"

class CommitDiffTest < ActiveSupport::TestCase
  setup do
    @tmp = Dir.mktmpdir("pulse-diff-test")
    @url = create_remote(@tmp)
    @user = User.register!(email: "ana@example.com", name: "Ana", password: "password123")
    @project = Project.create!(user: @user, name: "Repo", repo_url: @url, repo_name: "repo-#{SecureRandom.hex(4)}")
    ProjectCloner.new(@project).run
    assert @project.reload.ready?, @project.error

    # Another clone makes the commit, so the project's clone has to fetch it.
    @work = File.join(@tmp, "work")
    sh(@tmp, "clone", "-q", "--branch", "dev", @url, @work)
    File.write(File.join(@work, "old.txt"), "keep\n" * 20)
    File.write(File.join(@work, "gone.txt"), "bye\n")
    commit("setup")
  end

  teardown do
    FileUtils.rm_rf(@project.dir)
    FileUtils.rm_rf(@tmp)
  end

  def commit(message)
    sh(@work, "add", "-A")
    sh(@work, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", message)
    sh(@work, "push", "-q", "origin", "dev")
    sh(@work, "rev-parse", "HEAD")
  end

  test "lists each file the commit changed, with its patch" do
    File.write(File.join(@work, "README.md"), "hello\nworld\n")
    File.write(File.join(@work, "new file.txt"), "a\nb\n \n")
    File.delete(File.join(@work, "gone.txt"))
    sh(@work, "mv", "old.txt", "renamed.txt")
    File.write(File.join(@work, "logo.bin"), "\x00\x01\x02".b)
    sha = commit("run")

    files = CommitDiff.for(@project, sha).files.index_by(&:path)
    assert_equal [ "README.md", "gone.txt", "logo.bin", "new file.txt", "renamed.txt" ], files.keys.sort

    readme = files["README.md"]
    assert_equal [ "modified", 1, 0, false, false ], [ readme.status, readme.additions, readme.deletions, readme.binary, readme.too_large ]
    assert_match(/^@@ .* @@\n hello\n\+world\n\z/, readme.patch)
    # Trailing whitespace in the patch is kept.
    assert files["new file.txt"].patch.end_with?("+ \n")
    assert_equal [ "added", 3 ], [ files["new file.txt"].status, files["new file.txt"].additions ]
    assert_equal [ "deleted", 1 ], [ files["gone.txt"].status, files["gone.txt"].deletions ]
    renamed = files["renamed.txt"]
    assert_equal [ "renamed", "old.txt", 0, 0 ], [ renamed.status, renamed.old_path, renamed.additions, renamed.deletions ]
    logo = files["logo.bin"]
    assert_equal [ "added", true, nil ], [ logo.status, logo.binary, logo.patch ]
  end

  test "big patches are left out" do
    File.write(File.join(@work, "big.txt"), "line\n" * 60_000)
    File.write(File.join(@work, "small.txt"), "hi\n")
    sha = commit("big")

    files = CommitDiff.for(@project, sha).files.index_by(&:path)
    assert_equal [ true, nil, 60_000 ], [ files["big.txt"].too_large, files["big.txt"].patch, files["big.txt"].additions ]
    assert_equal "+hi\n", files["small.txt"].patch.lines.last
  end

  test "rejects anything but a SHA" do
    assert_raises(Git::Error) { CommitDiff.for(@project, "--output=/tmp/x") }
    assert_raises(Git::Error) { CommitDiff.for(@project, "0" * 40) }
  end

  test "commit URLs on the repository's website" do
    url = ->(repo_url, git_host = nil) { GitHosts.commit_url(Project.new(repo_url:, git_host:), "abc123") }

    assert_equal "https://github.com/acme/app/commit/abc123", url.("https://x-access-token@GitHub.com/acme/app.git")
    assert_equal "https://github.com/acme/app/commit/abc123", url.("git@github.com:acme/app.git")
    assert_equal "https://gitlab.com/group/sub/app/-/commit/abc123", url.("ssh://git@gitlab.com:2222/group/sub/app.git")
    gitea = GitHost.new(source: "gitea", base_url: "https://codeberg.org:8443")
    assert_equal "https://codeberg.org:8443/acme/app/commit/abc123", url.("https://codeberg.org:8443/acme/app", gitea)
    assert_nil url.("https://git.example.com/acme/app.git"), "unknown kind of host"
    assert_nil url.(@url), "local path"
  end
end
