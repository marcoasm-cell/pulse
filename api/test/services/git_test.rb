require "test_helper"

# Exercises the git service against a local bare repository.
class GitTest < ActiveSupport::TestCase
  test "clone, sync, commit and push" do
    Dir.mktmpdir("pulse-git-test") do |tmp|
      url = create_remote(tmp)
      auth = Git::NO_AUTH
      pulse = Git::Identity.new(name: "Pulse", email: "pulse@test")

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
      assert_nil Git.commit_all(work, "feature: noop", committer: pulse)

      # Someone else pushes to dev meanwhile; our push must rebase and succeed.
      other = File.join(tmp, "other")
      sh(tmp, "clone", "-b", "dev", url, other)
      File.write(File.join(other, "other.txt"), "theirs\n")
      sh(other, "add", ".")
      sh(other, "-c", "user.name=o", "-c", "user.email=o@o", "commit", "-m", "theirs")
      sh(other, "push", "origin", "dev")

      File.write(File.join(work, "feature.txt"), "ours\n")
      assert Git.commit_all(work, "feature: add feature.txt\n\nPulse run #1", committer: pulse)
      pushed = Git.push(work, "dev", auth, committer: pulse)

      assert_equal pushed, sh(url, "rev-parse", "dev")
      assert_equal "feature: add feature.txt|Pulse <pulse@test>|Pulse <pulse@test>", sh(url, "log", "-1", "--format=%s|%an <%ae>|%cn <%ce>", "dev")

      # Authored by someone else, still committed by Pulse.
      File.write(File.join(work, "ana.txt"), "ana\n")
      Git.commit_all(work, "feature: add ana.txt", committer: pulse, author: Git::Identity.new(name: "Ana", email: "ana@example.com"))
      assert_equal "Ana <ana@example.com>|Pulse <pulse@test>", sh(work, "log", "-1", "--format=%an <%ae>|%cn <%ce>")
      assert_equal "theirs", sh(url, "show", "dev:other.txt")
      assert_equal sh(url, "rev-parse", "dev~2"), sh(url, "rev-parse", "main"), "main untouched"
    end
  end

  test "https credentials go in the environment" do
    config = ->(auth) { (0...auth.env["GIT_CONFIG_COUNT"].to_i).to_h { |i| auth.env.values_at("GIT_CONFIG_KEY_#{i}", "GIT_CONFIG_VALUE_#{i}") } }

    off = { "credential.helper" => "", "core.hooksPath" => "/dev/null", "core.fsmonitor" => "false" }
    assert_equal(off.merge(
      "http.extraHeader" => "Authorization: Basic #{Base64.strict_encode64("x-access-token:secret")}"),
      config.(Git::Auth.new(token: "secret")))
    assert_equal(off, config.(Git::NO_AUTH))

    # Scoped to its host: git doesn't send it anywhere else.
    assert_equal(off.merge(
      "http.https://gitlab.com/.extraHeader" => "Authorization: Basic #{Base64.strict_encode64("oauth2:secret")}"),
      config.(Git::Auth.new(username: "oauth2", token: "secret", url: "https://gitlab.com/")))
  end

  test "credentials the service user stored are never used" do
    Dir.mktmpdir do |dir|
      store = File.join(dir, "credentials")
      File.write(store, "https://someone:stored-token@github.com\n")
      File.write(File.join(dir, "gitconfig"), "[credential]\n\thelper = store --file=#{store}\n")
      fill = ->(env) do
        Open3.capture3({ "GIT_CONFIG_GLOBAL" => File.join(dir, "gitconfig"), "GIT_TERMINAL_PROMPT" => "0" }.merge(env),
          "git", "credential", "fill", stdin_data: "protocol=https\nhost=github.com\n\n", chdir: dir).first
      end

      assert_includes fill.({}), "password=stored-token", "the helper is set up"
      assert_not_includes fill.(Git::NO_AUTH.env), "stored-token"
      assert_not_includes fill.(Git::Auth.new(token: "project-token", url: "https://github.com/").env), "stored-token"
    end
  end
end
