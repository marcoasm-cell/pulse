# Runs code from a project (the agent CLIs, the project's commands) isolated
# from Pulse with bubblewrap: own user, PID, IPC and mount namespaces, and only
#   - the system (/usr, a few files from /etc) and Sandbox settings `paths`, read-only;
#   - the project's clone (or its live app's checkout) at /workspace, with its
#     .git read-only, so nothing in there (hooks, config) can make Pulse's own
#     git commands run code;
#   - the project's own home (CLI sessions and caches), at /home/agent;
#   - a fresh /tmp, /proc and /dev;
#   - the network;
#   - the project's temporary databases, started in its /tmp (see SandboxDatabases).
# Not the Pulse config (encryption key, JWT secret), the database password in
# Pulse's environment, the service user's home (SSH keys, other projects) or
# other processes. The environment is only what the caller passes.
module Sandbox
  class Error < StandardError; end

  WORKDIR = "/workspace".freeze
  HOME = "/home/agent".freeze
  # First, the languages the project installed with mise in its home (see
  # Preparation), then the server's.
  PATH = "#{HOME}/.local/share/mise/shims:/usr/local/bin:/usr/bin:/bin".freeze

  # mise reads the usual version files, trusts the project's config and, in
  # folders without a version, uses one that's installed. Gems go to the
  # project's home: the system's folders are read-only.
  TOOLS_ENV = {
    "MISE_YES" => "1", "MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS" => "ruby,node,python",
    "MISE_TRUSTED_CONFIG_PATHS" => WORKDIR, "MISE_SHIMS_FALLBACK_TO_INSTALLED" => "true",
    "BUNDLE_PATH" => "#{HOME}/.bundle/gems"
  }.freeze

  # What the programs inside need from /etc: DNS, TLS roots, users, the
  # dynamic loader's cache, Debian alternatives, time zone.
  ETC = %w[
    /etc/alternatives /etc/ca-certificates /etc/ssl /etc/pki /etc/resolv.conf /etc/hosts /etc/nsswitch.conf
    /etc/gai.conf /etc/host.conf /etc/passwd /etc/group /etc/ld.so.cache /etc/ld.so.conf /etc/ld.so.conf.d
    /etc/localtime /etc/timezone /etc/mime.types /etc/gitconfig
  ].freeze

  # Passed through from Pulse's environment when set (proxies, extra CA certificates).
  PASSTHROUGH_ENV = %w[
    LANG LC_ALL http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY NODE_EXTRA_CA_CERTS SSL_CERT_FILE
  ].freeze

  module_function

  def settings = Pulse.settings.sandbox

  def enabled? = settings.enabled

  # The project's home inside the sandbox, kept between runs (Claude Code
  # sessions, so follow-ups can resume them, and tool caches).
  def home_for(project)
    settings.homes_dir.join(project.id.to_s)
  end

  # How to spawn `argv` for `project`: [env, argv, chdir]. With the sandbox off,
  # the command runs as is in the clone, with Pulse's environment plus `env`,
  # and without the project's databases (they need the sandbox to go away).
  # `interactive` keeps the terminal it's given (a web terminal's PTY): bwrap
  # otherwise starts a new session, so the sandbox can't type into Pulse's
  # terminal, which with a PTY of its own is only its own. `workdir` is the
  # folder mounted at /workspace, the clone unless given; `read_only` mounts it
  # read-only (chats, which only read the project).
  def command(project, argv, env: {}, interactive: false, workdir: project.dir, read_only: false)
    return [ env, argv, workdir.to_s ] unless enabled?

    home = home_for(project)
    FileUtils.mkdir_p(home, mode: 0o700)
    databases = Array(project.try(:databases))
    if databases.any?
      db_env, argv = SandboxDatabases.wrap(databases, argv)
      env = db_env.merge(env)
    end
    vars = PASSTHROUGH_ENV.filter_map { |k| [ k, ENV[k] ] if ENV[k] }.to_h
      .merge("HOME" => HOME, "PATH" => path, "USER" => "agent", "TMPDIR" => "/tmp", "LANG" => ENV.fetch("LANG", "C.UTF-8"))
      .merge(TOOLS_ENV)
      .merge(env)

    wrapped = [
      settings.bwrap,
      "--die-with-parent", *("--new-session" unless interactive),
      "--unshare-all", "--share-net",
      "--clearenv", *vars.flat_map { |k, v| [ "--setenv", k, v.to_s ] },
      "--ro-bind", "/usr", "/usr",
      *system_links,
      *ETC.select { |p| File.exist?(p) }.flat_map { |p| [ "--ro-bind", p, p ] },
      *settings.paths.select { |p| File.exist?(p) }.flat_map { |p| [ "--ro-bind", p, p ] },
      "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
      "--bind", home.to_s, HOME,
      (read_only ? "--ro-bind" : "--bind"), workdir.to_s, WORKDIR,
      *(git_dir_read_only(workdir) unless read_only),
      "--chdir", WORKDIR,
      "--", *argv
    ]
    [ {}, wrapped, workdir.to_s ]
  end

  # Runs `true` in a sandbox and raises Error with what went wrong when it
  # can't start (bwrap missing, user namespaces not allowed...).
  def check!
    return unless enabled?

    Dir.mktmpdir("pulse-sandbox-check") do |dir|
      project = Data.define(:id, :dir).new(id: "check", dir: Pathname(dir))
      _, argv, chdir = command(project, [ "true" ])
      out, status = Open3.capture2e(*argv, chdir:)
      raise Error, "sandbox doesn't start: #{out.strip.presence || status}" unless status.success?
    ensure
      FileUtils.rm_rf(home_for(project)) if project
    end
  rescue SystemCallError => e
    raise Error, "sandbox doesn't start: #{settings.bwrap}: #{e.message}"
  end

  # Inside, PATH also has the `bin` folders among the extra paths.
  def path
    extra = settings.paths.select { |p| File.basename(p) == "bin" }
    [ *extra, PATH ].join(":")
  end

  # Merged-/usr systems have /bin, /lib... as links into /usr; others get them bound.
  def system_links
    %w[/bin /sbin /lib /lib32 /lib64 /libx32].flat_map do |dir|
      if File.symlink?(dir) then [ "--symlink", File.readlink(dir), dir ]
      elsif File.directory?(dir) then [ "--ro-bind", dir, dir ]
      else []
      end
    end
  end

  def git_dir_read_only(workdir)
    git = Pathname(workdir).join(".git")
    git.exist? ? [ "--ro-bind", git.to_s, "#{WORKDIR}/.git" ] : []
  end
end
