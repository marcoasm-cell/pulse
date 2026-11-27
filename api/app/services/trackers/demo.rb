# Made-up tasks for development, so the Tasks page can be seen without a real
# tracker. Used instead of the real client, in development only, for
# integrations whose token is "demo" (see db/seeds.rb); "demo-error" fails.
class Trackers::Demo < Trackers::Client
  TOKENS = %w[demo demo-error].freeze

  # [key, title, status, project, minutes ago]
  TASKS = {
    "jira" => [
      [ "PULSE-142", "Show run duration on the project page", "In Progress", "Pulse", 12 ],
      [ "PULSE-139", "Runs list: paginate instead of loading the last 500 runs at once, and keep the filters " \
        "in the URL so the back button works", "To Do", "Pulse", 180 ],
      [ "PULSE-131", "Dispatcher picks up cancelled runs after a restart", "In Review", "Pulse", 60 * 26 ],
      [ "OPS-77", "Rotate the deploy key for the staging server", "Blocked", "Operations", 60 * 24 * 5 ]
    ],
    "github" => [
      [ "#58", "Broken anchor links in the API reference", "open", "example/docs-site", 45 ],
      [ "#212", "Dark mode: code blocks have low contrast", "open", "example/website", 60 * 7 ],
      [ "#9", "Document the pulse.toml options", "open", "example/pulse", 60 * 24 * 12 ]
    ],
    "linear" => [
      [ "ENG-1024", "Retry failed S3 uploads with backoff", "Todo", "Data Pipeline", 5 ],
      [ "ENG-998", "Add a health check endpoint", "In Progress", "Platform", 60 * 3 ],
      [ "ENG-951", "Investigate slow invoice PDF generation", "Backlog", nil, 60 * 24 * 40 ]
    ],
    "trello" => [
      [ "#14", "Write the release notes for 0.4", nil, "Roadmap", 60 * 30 ],
      [ "#3", "Pick a logo", "Doing", "Roadmap", 60 * 24 * 90 ]
    ],
    "gitlab" => [
      [ "#301", "Upgrade to Ruby 3.5", "opened", "example/infra", 60 * 2 ]
    ],
    "openproject" => [
      [ "#4412", "Migrate the wiki to the new server", "New", "Internal tools", 60 * 50 ]
    ]
  }.freeze

  def self.for?(integration)
    Rails.env.development? && TOKENS.include?(integration.token)
  end

  def initialize(integration)
    @source = integration.source
    @base_url = integration.base_url.presence || "https://#{@source}.example.com"
    @error = integration.token == "demo-error"
  end

  def account
    fail_if_error
    "demo@example.com"
  end

  def tasks
    fail_if_error
    TASKS.fetch(@source, []).each_with_index.map do |(key, title, status, project, minutes), i|
      task(id: "demo-#{i}", key:, title:, status:, project:, project_id: project&.parameterize,
        url: "#{@base_url}/demo/#{key.delete("#")}", updated_at: minutes.minutes.ago)
    end
  end

  def projects
    fail_if_error
    names = TASKS.fetch(@source, []).filter_map { |task| task[3] }.uniq
    sorted(names.map { |name| project(id: name.parameterize, name:) })
  end

  private
    def fail_if_error
      raise Trackers::Error, "access denied (HTTP 401); check the credentials" if @error
    end
end
