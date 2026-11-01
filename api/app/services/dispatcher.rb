# The cron job that picks up queued tasks and runs them. Started by Puma
# (config/puma.rb), so it runs once, inside the server process.
class Dispatcher
  class << self
    def start
      orphaned = Task.fail_orphaned
      Rails.logger.warn("marked #{orphaned} tasks interrupted by a restart as failed") if orphaned > 0

      spec = Pulse.settings.dispatch_cron
      @scheduler = Rufus::Scheduler.new
      # Skips a tick while the previous one is still dispatching.
      @scheduler.cron(spec, overlap: false) { Rails.application.executor.wrap { dispatch } }
      Rails.logger.info("task dispatcher scheduled: #{spec}")
    end

    # Stops dispatching and kills the running tasks; they are marked failed on
    # the next start if they can't record their outcome in time.
    def stop
      @scheduler&.shutdown
      Pulse.running.each_value(&:set)
      deadline = Time.current + 5
      sleep 0.1 while Pulse.running.size > 0 && Time.current < deadline
    end

    def dispatch
      free = Pulse.settings.max_parallel_tasks - Task.running.count
      return if free <= 0

      Task.claim_next(free).each { |task| TaskRunner.start(task) }
    rescue => e
      Rails.logger.error("dispatch tasks: #{e.message}")
    end
  end
end
