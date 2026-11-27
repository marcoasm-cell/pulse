# Puma serves the API and the web app. The agent run dispatcher is not started
# here for now (call Dispatcher.start / Dispatcher.dispatch by hand). Keep a
# single process (no workers): runs in progress are tracked in memory.
require_relative "../lib/pulse/settings"

threads_count = ENV.fetch("RAILS_MAX_THREADS", 5)
threads threads_count, threads_count

# `listen` from the pulse config (PULSE_LISTEN overrides it).
bind Pulse::Settings.current.bind_url

# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart if ENV.fetch("RAILS_ENV", "development") == "development"

pidfile ENV["PIDFILE"] if ENV["PIDFILE"]
