require "test_helper"

# Exercises the git service against a local bare repository.
class GitTest < ActiveSupport::TestCase
  test "clone, sync, commit and push" do
    Dir.mktmpdir("pulse-git-test") do |tmp|
      url = create_remote(tmp)
      auth = Git::NO_AUTH
      author = { author_name: "Pulse", author_email: "pulse@test" }

      assert Git.remote_branch_exists?(tmp, url, "dev", auth)
      assert_not Git.remote_branch_exists?(tmp, url, "nope", auth)

      work = File.join(tmp, "work")
      Git.clone(tmp, url, "dev", work, auth)

      # Leftovers from a previous run are discarded by sync.
      File.write(File.join(work, "README.md"), "dirty\n")
      File.write(File.join(work, "stray.txt"), "x")
      Git.sync(work, "dev", auth)
      assert_equal "hello\n", File.read(File.join(work, "README.md"))
      assert_not File.exist?(File.join(work, "stray.txt"))

      # Nothing changed -> no commit.
      assert_nil Git.commit_all(work, "feature: noop", **author)

      # Someone else pushes to dev meanwhile; our push must rebase and succeed.
      other = File.join(tmp, "other")
      sh(tmp, "clone", "-b", "dev", url, other)
      File.write(File.join(other, "other.txt"), "theirs\n")
      sh(other, "add", ".")
      sh(other, "-c", "user.name=o", "-c", "user.email=o@o", "commit", "-m", "theirs")
      sh(other, "push", "origin", "dev")

      File.write(File.join(work, "feature.txt"), "ours\n")
      assert Git.commit_all(work, "feature: add feature.txt\n\nPulse run #1", **author)
      pushed = Git.push(work, "dev", auth)

      assert_equal pushed, sh(url, "rev-parse", "dev")
      assert_equal "feature: add feature.txt|Pulse", sh(url, "log", "-1", "--format=%s|%an", "dev")
      assert_equal "theirs", sh(url, "show", "dev:other.txt")
      assert_equal sh(url, "rev-parse", "dev~2"), sh(url, "rev-parse", "main"), "main untouched"
    end
  end

  test "https credentials go in the environment" do
    env = Git::Auth.new(token: "secret").env
    assert_equal "Authorization: Basic #{Base64.strict_encode64("x-access-token:secret")}", env["GIT_CONFIG_VALUE_0"]
    assert_equal "http.extraHeader", env["GIT_CONFIG_KEY_0"]
    assert_empty Git::NO_AUTH.env

    # Scoped to its host: git doesn't send it anywhere else.
    env = Git::Auth.new(username: "oauth2", token: "secret", url: "https://gitlab.com/").env
    assert_equal "http.https://gitlab.com/.extraHeader", env["GIT_CONFIG_KEY_0"]
    assert_equal "Authorization: Basic #{Base64.strict_encode64("oauth2:secret")}", env["GIT_CONFIG_VALUE_0"]
  end
end
