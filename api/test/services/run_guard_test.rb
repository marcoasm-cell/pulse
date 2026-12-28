require "test_helper"

class RunGuardTest < ActiveSupport::TestCase
  setup do
    @tmp = Dir.mktmpdir("pulse-guard-test")
    sh(@tmp, "init", "-b", "main")
    30.times { |i| File.write(File.join(@tmp, "f#{i}.txt"), "file #{i}\n" * 5) }
    @base = commit
  end

  teardown { FileUtils.rm_rf(@tmp) }

  test "small changes are fine" do
    write "f1.txt", "changed\n"
    write "src/new.rb", "password = params[:password]\ntoken: \"\#{token}\"\npassword: \"password123\"\n"
    assert_empty reasons
  end

  test "too many files or deletions" do
    12.times { |i| FileUtils.rm(File.join(@tmp, "f#{i}.txt")) }
    assert_equal [ "it deletes 12 files (the limit is 10)" ], reasons
    assert_equal [ "it changes 12 files (the limit is 11)" ], reasons(max_files: 11, max_deletions: 0)
    assert_empty reasons(max_files: 0, max_deletions: 0)
  end

  test "renames aren't deletions" do
    FileUtils.mkdir_p(File.join(@tmp, "moved"))
    12.times { |i| FileUtils.mv(File.join(@tmp, "f#{i}.txt"), File.join(@tmp, "moved")) }
    assert_empty reasons
  end

  test "protected files, at any depth, also when moved away or deleted" do
    %w[.github/workflows/deploy.yml deploy.sh backend/Dockerfile docker-compose.prod.yaml compose.yml web/.env.production].each do |path|
      write path, "x\n"
      assert_equal [ "it changes protected files: #{path}" ], reasons, path
      sh(@tmp, "reset", "--hard", @base)
      sh(@tmp, "clean", "-fd")
    end
    %w[docs/deploy.md src/environment.rb src/composer.yml].each { |path| write path, "x\n" }
    assert_empty reasons

    write "deploy.sh", "echo one\necho two\necho three\n"
    @base = commit
    FileUtils.mv(File.join(@tmp, "deploy.sh"), File.join(@tmp, "other.sh"))
    assert_equal [ "it changes protected files: deploy.sh" ], reasons
  end

  test "secrets are named by kind and file, never shown" do
    key = "AKIA" + "ABCDEFGHIJKLMNOP"
    write "config/aws.rb", "key = '#{key}'\n"
    write "ação.js", "const apiKey = \"a1b2c3d4e5f6a7b8c9d0\";\n"
    write "id_rsa", "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nabc\n"
    found = reasons.sole
    assert_equal "it may contain secrets: a password or key in ação.js, an AWS access key in config/aws.rb, a private key in id_rsa",
      found.sub(/: (.*)/) { ": #{$1.split(", ").sort_by { |s| s[/in (.*)/, 1].unicode_normalize(:nfd) }.join(", ")}" }
    assert_not_includes found, key
    assert_empty reasons(check_secrets: false)
  end

  test "removing a secret is fine, and a line that looks like a header is still checked" do
    write "a.txt", "AKIA" + "ABCDEFGHIJKLMNOP\n"
    @base = commit
    write "a.txt", "gone\n"
    assert_empty reasons
    write "a.txt", "++ AKIA" + "ABCDEFGHIJKLMNOP\n"
    assert_equal [ "it may contain secrets: an AWS access key in a.txt" ], reasons
  end

  private
    def write(path, text)
      file = File.join(@tmp, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, text)
    end

    def commit
      sh(@tmp, "add", "-A")
      sh(@tmp, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "x")
      sh(@tmp, "rev-parse", "HEAD")
    end

    def reasons(**limits)
      RunGuard.reasons(@tmp, @base, commit_or_head, Pulse.settings.runs.with(**limits))
    end

    def commit_or_head
      sh(@tmp, "status", "--porcelain").empty? ? sh(@tmp, "rev-parse", "HEAD") : commit
    end
end
