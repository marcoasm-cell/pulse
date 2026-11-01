require "open3"

# Clone / sync / commit / push via the git CLI.
module Git
  class Error < StandardError; end

  # HTTPS credentials for a repository. SSH URLs ignore this and use the
  # service user's SSH keys.
  Auth = Data.define(:username, :token) do
    def initialize(username: nil, token: nil) = super

    # Passed through the environment so the token never appears in argv or .git/config.
    def env
      return {} unless token

      basic = Base64.strict_encode64("#{username || "x-access-token"}:#{token}")
      { "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "http.extraHeader",
        "GIT_CONFIG_VALUE_0" => "Authorization: Basic #{basic}" }
    end
  end

  NO_AUTH = Auth.new

  module_function

  def remote_branch_exists?(cwd, url, branch, auth)
    run(cwd, auth, "ls-remote", "--heads", url, branch, what: "ls-remote").present?
  end

  def clone(cwd, url, branch, dest, auth)
    run(cwd, auth, "clone", "--branch", branch, url, dest.to_s, what: "clone")
  end

  # Resets the working copy to the latest `origin/<branch>`, discarding any
  # leftovers from a previous task.
  def sync(dir, branch, auth)
    run(dir, auth, "fetch", "origin", branch, what: "fetch")
    run(dir, auth, "checkout", "-B", branch, "origin/#{branch}", what: "checkout")
    run(dir, auth, "reset", "--hard", "origin/#{branch}", what: "reset")
    run(dir, auth, "clean", "-fd", what: "clean")
  end

  # Stages and commits everything. Returns the new commit SHA, or nil when
  # there was nothing to commit.
  def commit_all(dir, message, author_name:, author_email:)
    run(dir, NO_AUTH, "add", "-A", what: "add")
    return if run(dir, NO_AUTH, "status", "--porcelain", what: "status").empty?

    run(dir, NO_AUTH, "-c", "user.name=#{author_name}", "-c", "user.email=#{author_email}",
      "commit", "-m", message, what: "commit")
    run(dir, NO_AUTH, "rev-parse", "HEAD", what: "rev-parse")
  end

  # Pushes HEAD to `origin/<branch>`. If the branch moved meanwhile, rebases
  # onto it once and retries. Returns the pushed commit SHA.
  def push(dir, branch, auth)
    begin
      run(dir, auth, "push", "origin", "HEAD:#{branch}", what: "push")
    rescue Error
      run(dir, auth, "pull", "--rebase", "origin", branch, what: "pull --rebase")
      run(dir, auth, "push", "origin", "HEAD:#{branch}", what: "push")
    end
    run(dir, auth, "rev-parse", "HEAD", what: "rev-parse")
  end

  def run(dir, auth, *args, what:)
    env = {
      "GIT_TERMINAL_PROMPT" => "0",
      "GIT_SSH_COMMAND" => "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
    }.merge(auth.env)
    out, err, status = ActiveSupport::Dependencies.interlock.permit_concurrent_loads do
      Open3.capture3(env, "git", *args, chdir: dir.to_s, stdin_data: "")
    end
    raise Error, "git #{what} failed: #{err.strip}" unless status.success?

    out.strip
  rescue SystemCallError => e
    raise Error, "spawn git for #{what}: #{e.message}"
  end
end
