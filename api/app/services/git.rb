require "open3"

# Clone / sync / commit / push via the git CLI.
module Git
  class Error < StandardError; end

  # HTTPS credentials for a repository (see GitHosts.auth_for). SSH URLs ignore
  # this and use the service user's SSH keys. With `url` (`https://host/`), git
  # only sends them to that host, not to redirects or submodules elsewhere.
  Auth = Data.define(:username, :token, :url) do
    def initialize(username: nil, token: nil, url: nil) = super

    # Git config passed through the environment, so the token never appears in
    # argv or .git/config. Credential helpers are turned off: git uses this
    # token or none, never one the service user has stored (~/.git-credentials,
    # a keychain...). Hooks and fsmonitor are off too: nothing a clone holds
    # runs code when Pulse uses git on it.
    def env
      config = { "credential.helper" => "", "core.hooksPath" => "/dev/null", "core.fsmonitor" => "false" }
      if token
        basic = Base64.strict_encode64("#{username || "x-access-token"}:#{token}")
        config[url ? "http.#{url}.extraHeader" : "http.extraHeader"] = "Authorization: Basic #{basic}"
      end
      config.each_with_index.with_object({ "GIT_CONFIG_COUNT" => config.size.to_s }) do |((key, value), i), env|
        env["GIT_CONFIG_KEY_#{i}"] = key
        env["GIT_CONFIG_VALUE_#{i}"] = value
      end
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

  # Creates `branch` at HEAD and pushes it as a new branch on origin. Fails if
  # origin already has a different `branch`.
  def create_branch(dir, branch, auth)
    run(dir, NO_AUTH, "checkout", "-b", branch, what: "checkout -b")
    run(dir, auth, "push", "--set-upstream", "origin", "#{branch}:refs/heads/#{branch}", what: "push #{branch}")
  end

  # Points origin at `url` when it points somewhere else (the project's URL
  # changed after it was cloned). Returns whether it changed.
  def set_origin(dir, url)
    return false if run(dir, NO_AUTH, "remote", "get-url", "origin", what: "remote get-url") == url

    run(dir, NO_AUTH, "remote", "set-url", "origin", url, what: "remote set-url")
    true
  end

  # Creates `branch` on origin from `origin/<from>` when origin doesn't have it.
  # Returns whether it was created; someone else creating it meanwhile is fine.
  def ensure_remote_branch(dir, branch, from, auth)
    return false if remote_branch_exists?(dir, "origin", branch, auth)

    run(dir, auth, "fetch", "origin", "+refs/heads/#{from}:refs/remotes/origin/#{from}", what: "fetch #{from}")
    begin
      run(dir, auth, "push", "origin", "refs/remotes/origin/#{from}:refs/heads/#{branch}", what: "push #{branch}")
    rescue Error
      raise unless remote_branch_exists?(dir, "origin", branch, auth)
      return false
    end
    true
  end

  # Resets the working copy to the latest `origin/<branch>`, discarding any
  # leftovers from a previous run.
  def sync(dir, branch, auth)
    run(dir, auth, "fetch", "origin", branch, what: "fetch")
    run(dir, auth, "checkout", "-B", branch, "origin/#{branch}", what: "checkout")
    discard(dir, branch)
  end

  # Throws away uncommitted changes, untracked files and unpushed commits: back
  # to `origin/<branch>` as last fetched. Doesn't touch the remote.
  def discard(dir, branch)
    run(dir, NO_AUTH, "reset", "--hard", "origin/#{branch}", what: "reset")
    run(dir, NO_AUTH, "clean", "-fd", what: "clean")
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

  # The commit's changes: [numstat, patch] (see CommitDiff). Fetches it first
  # when the clone doesn't have it (e.g. it was re-cloned since).
  def show(dir, sha, auth)
    ensure_commit(dir, sha, auth)
    [ run(dir, NO_AUTH, "show", "--format=", "--find-renames", "--numstat", "-z", sha, what: "show --numstat", strip: false),
      run(dir, NO_AUTH, "show", "--format=", "--find-renames", "--patch", "--no-color", "--no-ext-diff", sha,
        what: "show --patch", strip: false) ]
  end

  # Fetches the commit `sha` when the clone doesn't have it.
  def ensure_commit(dir, sha, auth)
    run(dir, NO_AUTH, "cat-file", "-e", "#{sha}^{commit}", what: "cat-file")
  rescue Error
    run(dir, auth, "fetch", "--no-tags", "origin", sha, what: "fetch #{sha}")
  end

  # The full SHA of a commit-ish, or nil when there's no such commit.
  def resolve(dir, rev)
    run(dir, NO_AUTH, "rev-parse", "--verify", "--quiet", "--end-of-options", "#{rev}^{commit}", what: "rev-parse")
  rescue Error
    nil
  end

  # The type of `<sha>:<path>` (tree, blob or commit for a submodule) and its
  # size in bytes (nil for trees); nil when there's nothing there.
  def object_info(dir, sha, path)
    out = run(dir, NO_AUTH, "cat-file", "--batch-check=%(objecttype) %(objectsize)", what: "cat-file",
      stdin: "#{sha}:#{path}\n")
    type, size = out.split
    [ type, (size.to_i if type == "blob") ] unless out.end_with?("missing") || type.nil?
  end

  # `git ls-tree --long` of the tree at `<sha>:<path>`, raw (-z).
  def ls_tree(dir, sha, path)
    run(dir, NO_AUTH, "ls-tree", "-z", "--long", "--end-of-options", "#{sha}:#{path}", what: "ls-tree", strip: false)
  end

  # A file's bytes at `<sha>:<path>`.
  def blob(dir, sha, path)
    run(dir, NO_AUTH, "cat-file", "blob", "#{sha}:#{path}", what: "cat-file", strip: false, binary: true)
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

  # `strip: false` keeps the output as is (patches end in significant whitespace).
  # `stdin` is fed to git; `binary: true` returns the raw bytes.
  def run(dir, auth, *args, what:, strip: true, stdin: "", binary: false)
    env = {
      "GIT_TERMINAL_PROMPT" => "0",
      "GIT_SSH_COMMAND" => "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
    }.merge(auth.env)
    out, err, status = ActiveSupport::Dependencies.interlock.permit_concurrent_loads do
      Open3.capture3(env, "git", *args, chdir: dir.to_s, stdin_data: stdin, binmode: binary)
    end
    raise Error, "git #{what} failed: #{err.strip}" unless status.success?

    strip ? out.strip : out
  rescue SystemCallError => e
    raise Error, "spawn git for #{what}: #{e.message}"
  end
end
