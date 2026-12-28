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

  # Who a commit is by: its author or committer.
  Identity = Data.define(:name, :email) do
    def env(role) = { "GIT_#{role}_NAME" => name, "GIT_#{role}_EMAIL" => email }
  end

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
    reset(dir, "origin/#{branch}")
  end

  # The working copy exactly as in `rev`.
  def reset(dir, rev)
    run(dir, NO_AUTH, "reset", "--hard", rev, what: "reset")
    run(dir, NO_AUTH, "clean", "-fd", what: "clean")
  end

  # Stages and commits everything, authored by `author` (the committer
  # without one) and committed by `committer` (Identity). Returns the new
  # commit SHA, or nil when there was nothing to commit.
  def commit_all(dir, message, committer:, author: nil)
    run(dir, NO_AUTH, "add", "-A", what: "add")
    return if run(dir, NO_AUTH, "status", "--porcelain", what: "status").empty?

    env = (author || committer).env("AUTHOR").merge(committer.env("COMMITTER"))
    run(dir, NO_AUTH, "commit", "-m", message, what: "commit", env:)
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

  # The files changed between two commits: [status, path] each, or
  # [status, old path, new path] for a rename; status is git's letter.
  def changes(dir, from, to)
    fields = run(dir, NO_AUTH, "diff", "--name-status", "--find-renames", "-z", from, to, what: "diff --name-status",
      strip: false).force_encoding(Encoding::UTF_8).scrub.split("\0")
    changes = []
    until fields.empty?
      status = fields.shift[0]
      changes << [ status, *fields.shift(status.in?(%w[R C]) ? 2 : 1) ]
    end
    changes
  end

  # What changed between two commits, without context lines.
  def patch(dir, from, to)
    run(dir, NO_AUTH, "-c", "core.quotePath=false", "diff", "--unified=0", "--no-color", "--no-ext-diff", "--no-textconv",
      "--src-prefix=a/", "--dst-prefix=b/", from, to, what: "diff", strip: false)
  end

  # Points the local branch `name` (not the one checked out) at `sha`.
  def set_branch(dir, name, sha)
    run(dir, NO_AUTH, "branch", "--force", "--no-track", name, sha, what: "branch #{name}")
  end

  def delete_branch(dir, name)
    run(dir, NO_AUTH, "branch", "-D", name, what: "branch -D #{name}") if resolve(dir, "refs/heads/#{name}")
  end

  # Applies the commits of `sha` that HEAD doesn't have to the working copy,
  # without committing them. Fails, naming the files, on conflicts.
  def apply(dir, sha)
    base = run(dir, NO_AUTH, "merge-base", "HEAD", sha, what: "merge-base")
    cherry_pick(dir, "--no-commit", "#{base}..#{sha}")
  end

  # Puts the commits of `sha` that `origin/<branch>` doesn't have on top of it
  # and pushes them. In a worktree of its own when they need rebasing, so a run
  # using the working copy isn't disturbed. Fails without pushing anything on
  # conflicts, or when the branch moves meanwhile. Returns the pushed SHA.
  def land(dir, sha, branch, auth, committer:)
    run(dir, auth, "fetch", "origin", "+refs/heads/#{branch}:refs/remotes/origin/#{branch}", what: "fetch #{branch}")
    target = resolve(dir, "refs/remotes/origin/#{branch}")
    unless ancestor?(dir, target, sha)
      base = run(dir, NO_AUTH, "merge-base", target, sha, what: "merge-base")
      sha = in_worktree(dir, target) do |tree|
        cherry_pick(tree, "#{base}..#{sha}", env: committer.env("COMMITTER"))
        run(tree, NO_AUTH, "rev-parse", "HEAD", what: "rev-parse")
      end
    end
    run(dir, auth, "push", "origin", "#{sha}:refs/heads/#{branch}", what: "push #{branch}")
    sha
  end

  # Yields a temporary checkout of `sha` that shares the clone's objects.
  def in_worktree(dir, sha)
    Dir.mktmpdir("pulse-worktree") do |tmp|
      tree = File.join(tmp, "tree")
      run(dir, NO_AUTH, "worktree", "add", "--quiet", "--detach", tree, sha, what: "worktree add")
      begin
        yield tree
      ensure
        run(dir, NO_AUTH, "worktree", "remove", "--force", tree, what: "worktree remove")
      end
    end
  end

  def cherry_pick(dir, *args, env: {})
    run(dir, NO_AUTH, "cherry-pick", *args, what: "cherry-pick", env:)
  rescue Error
    files = run(dir, NO_AUTH, "diff", "--name-only", "--diff-filter=U", what: "diff").split("\n")
    raise if files.empty?

    raise Error, "the changes conflict with what's on the branch now, in #{files.first(20).join(", ")}"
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

  # Every file at `sha`: its path => its blob's SHA.
  def files(dir, sha)
    run(dir, NO_AUTH, "ls-tree", "-r", "-z", "--end-of-options", sha, what: "ls-tree", strip: false)
      .force_encoding(Encoding::UTF_8).scrub.split("\0").to_h do |entry|
        info, path = entry.split("\t", 2)
        [ path, info.split.last ]
      end
  end

  # A file's bytes at `<sha>:<path>`.
  def blob(dir, sha, path)
    run(dir, NO_AUTH, "cat-file", "blob", "#{sha}:#{path}", what: "cat-file", strip: false, binary: true)
  end

  # Pushes HEAD to `origin/<branch>`. If the branch moved meanwhile, rebases
  # onto it once and retries. Returns the pushed commit SHA.
  def push(dir, branch, auth, committer:)
    begin
      run(dir, auth, "push", "origin", "HEAD:#{branch}", what: "push")
    rescue Error
      # The rebased commit keeps its author; `committer` commits it again.
      run(dir, auth, "pull", "--rebase", "origin", branch, what: "pull --rebase", env: committer.env("COMMITTER"))
      run(dir, auth, "push", "origin", "HEAD:#{branch}", what: "push")
    end
    run(dir, auth, "rev-parse", "HEAD", what: "rev-parse")
  end

  # What a promotion did to `branch`: `how` is created, up_to_date,
  # fast_forward or merged; `before` is nil for created; `commits` the
  # `git log --oneline` of what it brought in (the latest MAX_PROMOTED_COMMITS).
  Promotion = Data.define(:branch, :how, :before, :after, :commits)
  MAX_PROMOTED_COMMITS = 100

  # Brings `origin/<to>` up to `origin/<from>`: creates `to` when origin has no
  # such branch, fast-forwards it when it can, and otherwise merges `from` into
  # it (a merge commit by `author`, committed by `committer`). Fails without
  # pushing anything on conflicts, or when `to` moves meanwhile. Leaves HEAD
  # detached: check the working branch out again afterwards (see checkout).
  # Returns a Promotion.
  def promote(dir, from, to, auth, message:, committer:, author: nil)
    raise Error, "origin has no '#{from}' branch" unless remote_branch_exists?(dir, "origin", from, auth)

    run(dir, auth, "fetch", "origin", "+refs/heads/#{from}:refs/remotes/origin/#{from}", what: "fetch #{from}")
    source = resolve(dir, "refs/remotes/origin/#{from}")
    unless remote_branch_exists?(dir, "origin", to, auth)
      run(dir, auth, "push", "origin", "#{source}:refs/heads/#{to}", what: "push #{to}")
      return Promotion.new(branch: to, how: "created", before: nil, after: source, commits: log(dir, nil, source))
    end

    run(dir, auth, "fetch", "origin", "+refs/heads/#{to}:refs/remotes/origin/#{to}", what: "fetch #{to}")
    target = resolve(dir, "refs/remotes/origin/#{to}")
    if ancestor?(dir, source, target)
      return Promotion.new(branch: to, how: "up_to_date", before: target, after: target, commits: "")
    end

    how = if ancestor?(dir, target, source)
      "fast_forward"
    else
      run(dir, NO_AUTH, "checkout", "--quiet", "--force", "--detach", target, what: "checkout #{to}")
      merge(dir, from, to, source, message:, env: (author || committer).env("AUTHOR").merge(committer.env("COMMITTER")))
      source = run(dir, NO_AUTH, "rev-parse", "HEAD", what: "rev-parse")
      "merged"
    end
    # Not forced: rejected when someone pushed to `to` since it was fetched.
    run(dir, auth, "push", "origin", "#{source}:refs/heads/#{to}", what: "push #{to}")
    Promotion.new(branch: to, how:, before: target, after: source, commits: log(dir, target, source))
  end

  # Checks `origin/<branch>` out (as last fetched) as `branch`, whatever the
  # working copy was on, and throws away what's left over.
  def checkout(dir, branch)
    run(dir, NO_AUTH, "checkout", "--quiet", "--force", "-B", branch, "origin/#{branch}", what: "checkout #{branch}")
    discard(dir, branch)
  end

  # Merges `sha` (origin's `from`) into HEAD; on conflicts aborts the merge and
  # fails naming the conflicting files.
  def merge(dir, from, to, sha, message:, env:)
    run(dir, NO_AUTH, "merge", "--no-ff", "--no-edit", "-m", message, sha, what: "merge #{from} into #{to}", env:)
  rescue Error
    files = begin
      run(dir, NO_AUTH, "diff", "--name-only", "--diff-filter=U", what: "diff").split("\n")
    rescue Error
      []
    end
    begin
      run(dir, NO_AUTH, "merge", "--abort", what: "merge --abort")
    rescue Error
      # Nothing to abort: the merge didn't start.
    end
    raise if files.empty?

    raise Error, "merging #{from} into #{to} conflicts in #{files.first(20).join(", ")}" \
      "#{" and #{files.size - 20} more files" if files.size > 20}; resolve it on #{from} and promote again"
  end

  # Whether `a` is an ancestor of (or the same commit as) `b`.
  def ancestor?(dir, a, b)
    run(dir, NO_AUTH, "merge-base", "--is-ancestor", a, b, what: "merge-base")
    true
  rescue Error
    false
  end

  # `git log --oneline` of `from..to` (everything up to `to` without `from`).
  def log(dir, from, to)
    range = from ? "#{from}..#{to}" : to
    run(dir, NO_AUTH, "log", "--oneline", "--no-decorate", "-n", MAX_PROMOTED_COMMITS.to_s, range, what: "log")
  end

  # `strip: false` keeps the output as is (patches end in significant whitespace).
  # `stdin` is fed to git; `binary: true` returns the raw bytes.
  def run(dir, auth, *args, what:, strip: true, stdin: "", binary: false, env: {})
    env = {
      "GIT_TERMINAL_PROMPT" => "0",
      "GIT_SSH_COMMAND" => "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new"
    }.merge(auth.env, env)
    out, err, status = ActiveSupport::Dependencies.interlock.permit_concurrent_loads do
      Open3.capture3(env, "git", *args, chdir: dir.to_s, stdin_data: stdin, binmode: binary)
    end
    raise Error, "git #{what} failed: #{err.strip}" unless status.success?

    strip ? out.strip : out
  rescue SystemCallError => e
    raise Error, "spawn git for #{what}: #{e.message}"
  end
end
