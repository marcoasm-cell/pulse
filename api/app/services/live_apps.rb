# Live apps: a project's `dev` running on the server, at
# <scheme>://<slug>.<[live] domain>, for the people on the project.
#
# Starting one checks `dev` out in its own folder under [live] dir (agents keep
# working in the clone meanwhile), then runs the project's `live_setup` and
# `live_start` in the sandbox, with its temporary databases (see
# SandboxDatabases) and PORT, the port the app must listen on (127.0.0.1).
# Pulse::LiveProxy forwards the app's host to it. It stops when asked, when
# it exits, after [live] idle_minutes without requests, or with Pulse.
#
# Browsers get in with a cookie on the app's host: POST .../live/open gives a
# one-use link, valid TICKET_TTL seconds, that sets it. The app is on another
# origin than Pulse, so its code never sees Pulse's session.
#
# A project's app can be public (Project#live_public): anyone with the address
# gets in, so it isn't stopped for being idle and it's started again after
# Pulse restarts.
module LiveApps
  class Error < StandardError; end

  TICKET_TTL = 60
  COOKIE = "pulse_live".freeze
  COOKIE_TTL = 12.hours
  AUTH_PATH = "/__pulse/auth".freeze

  # Why an app is stopped when it's Pulse that went away.
  RESTARTED = "stopped: pulse restarted".freeze
  SHUT_DOWN = "stopped: pulse shut down".freeze

  module_function

  def settings = Pulse.settings.live

  def processes = Pulse.live_apps

  def lock = (@lock ||= Monitor.new)

  # Where the project's live app is checked out.
  def dir_for(project) = settings.dir.join(project.repo_name)

  # The project's live app, a new (stopped, unsaved) one if it never ran.
  def app_for(project)
    project.live_app || LiveApp.new(project:, slug: LiveApp.slug_for(project), status: "stopped")
  end

  # Starts the project's live app, or restarts it when it's running. Returns
  # the app, `starting`; it's `running` once it listens on its port.
  def start(project, user)
    raise Error, "live apps are off: set [live] domain in the config" unless settings.enabled?
    raise Error, "project is #{project.status}; its repository isn't cloned" unless project.ready?
    raise Error, "set the project's live start command first (Edit → Live app)" unless project.live?

    lock.synchronize do
      # A checkout in progress (git) isn't interrupted.
      raise Error, "the app is still stopping; try again in a moment" unless stop(project)

      running = LiveApp.where(status: LiveApp::ACTIVE).where.not(project_id: project.id).count
      if running >= settings.max_apps
        raise Error, "#{running} live apps are running already, the most there can be; stop one first"
      end

      app = app_for(project)
      app.update!(user:, status: "starting", port: SandboxDatabases.free_port, commit_sha: nil, error: nil, log: nil,
        started_at: Time.current, stopped_at: nil)
      processes[project.id] = LiveAppProcess.new(app).tap(&:start)
      app
    end
  end

  # Stops the project's live app, if it's running; `error` says why, for
  # stops Pulse decides. Whether it's stopped (it may still be finishing).
  def stop(project, error: nil)
    lock.synchronize do
      if (process = processes[project.id])
        process.stop(error:)
      else
        # Left running by a process that's gone.
        LiveApp.where(project_id: project.id, status: LiveApp::ACTIVE)
          .update_all(status: "stopped", port: nil, stopped_at: Time.current, error:)
        true
      end
    end
  end

  # When Pulse starts: whatever was running went with the previous process.
  def reset!
    LiveApp.where(status: LiveApp::ACTIVE)
      .update_all(status: "stopped", port: nil, stopped_at: Time.current, error: RESTARTED)
  end

  # When Pulse stops.
  def stop_all
    processes.values.each { |p| p.stop(error: SHUT_DOWN) }
  end

  # When Pulse starts, after reset!: the public apps that were up before.
  def resume_public
    LiveApp.stopped.where(error: [ RESTARTED, SHUT_DOWN ]).joins(:project).where(projects: { live_public: true }).each do |app|
      start(app.project, app.user)
    rescue Error => e
      Rails.logger.warn("live app not started again: project_id=#{app.project_id} #{e.message}")
    end
  end

  # The app, its URL and its output so far, for the API.
  def state(project)
    app = app_for(project)
    process = processes[project.id]
    app.as_json(except: %w[log]).merge(
      "enabled" => settings.enabled?, "configured" => project.live?, "url" => (app.url if settings.enabled?),
      "log" => process ? process.log : app.log
    )
  end

  # [host, port] to forward the app's requests to, while it's running.
  def upstream(project_id)
    processes[project_id]&.upstream
  end

  # A link that lets `user` in, once, for TICKET_TTL seconds.
  def open_url(app, user)
    ticket = SecureRandom.urlsafe_base64(32)
    Pulse.live_tickets[ticket] = [ app.project_id, user.id ]
    Concurrent::ScheduledTask.execute(TICKET_TTL) { Pulse.live_tickets.delete(ticket) }
    "#{app.url}#{AUTH_PATH}?#{{ ticket: }.to_query}"
  end

  # [project_id, user_id] of a ticket, once; nil for unknown or used ones.
  def take_ticket(ticket)
    Pulse.live_tickets.delete(ticket.to_s)
  end

  def cookie_value(project_id, user_id)
    verifier.generate({ "p" => project_id, "u" => user_id }, expires_in: COOKIE_TTL, purpose: :live)
  end

  # Whether the cookie lets its user into `app`: it's for that project, and
  # its user still sees the project. Public apps need none.
  def allowed?(cookie, app)
    return true if app.project.live_public
    data = verifier.verified(cookie.to_s, purpose: :live) or return false
    return false unless data["p"] == app.project_id

    user = User.find_by(id: data["u"]) or return false
    app.project.visible_to?(user)
  rescue ArgumentError
    false
  end

  def verifier
    Rails.application.message_verifier("pulse-live")
  end
end
