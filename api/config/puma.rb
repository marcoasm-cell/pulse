# Puma serves the API and the web app, and runs the dispatcher that starts the
# queued runs (unless `dispatch = false` under [scheduler]). Keep a single
# process (no workers): runs in progress are tracked in memory, so the
# dispatcher has to live in the same process as the API that cancels them.
require_relative "../lib/pulse/settings"

threads_count = ENV.fetch("RAILS_MAX_THREADS", 5)
threads threads_count, threads_count

# `listen` from the pulse config (PULSE_LISTEN overrides it).
bind Pulse::Settings.current.bind_url

# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart if ENV.fetch("RAILS_ENV", "development") == "development"

pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

# Live apps: whatever a previous process ran is gone; this one's stop with it.
after_booted { Rails.application.executor.wrap { LiveApps.reset!; LiveApps.resume_public } }
# Chat replies a previous process was writing are gone too.
after_booted { Rails.application.executor.wrap { ChatMessage.fail_orphaned } }
after_stopped { LiveApps.stop_all }

if Pulse::Settings.current.dispatch
  # Marks runs a previous process left `running` as failed, checks the sandbox
  # and schedules the dispatcher.
  after_booted { Rails.application.executor.wrap { Dispatcher.start } }
  # Cancels the runs in progress, giving them a few seconds to record it.
  after_stopped { Dispatcher.stop }
end
