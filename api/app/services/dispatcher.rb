# The cron job that picks up queued runs and starts them. Started by Puma when
# the server boots (config/puma.rb), unless `dispatch = false` under [scheduler].
class Dispatcher
  class << self
    def start
      orphaned = AgentRun.fail_orphaned
      Rails.logger.warn("marked #{orphaned} runs interrupted by a restart as failed") if orphaned > 0
      begin
        Sandbox.check!
      rescue Sandbox::Error => e
        Rails.logger.error("#{e.message}: runs will fail until it works (or [sandbox] enabled = false)")
      end

      spec = Pulse.settings.dispatch_cron
      @scheduler = Rufus::Scheduler.new
      # Skips a tick while the previous one is still dispatching.
      # The reloader (not just the executor) so a long-lived dispatcher picks up
      # changed code in development; it's a plain executor when reloading is off.
      @scheduler.cron(spec, overlap: false) { Rails.application.reloader.wrap { dispatch } }
      Rails.logger.info("run dispatcher scheduled: #{spec}")
    end

    # Stops dispatching and kills the runs (and chat replies) in progress; they are marked failed on
    # the next start if they can't record their outcome in time.
    def stop
      @scheduler&.shutdown
      Pulse.running.each_value(&:set)
      deadline = Time.current + 5
      sleep 0.1 while Pulse.running.size > 0 && Time.current < deadline
    end

    def dispatch
      free = Pulse.settings.max_parallel_runs - AgentRun.running.count
      return if free <= 0

      AgentRun.claim_next(free).each { |run| AgentRunner.start(run) }
    rescue => e
      Rails.logger.error("dispatch runs: #{e.message}")
    end
  end
end
