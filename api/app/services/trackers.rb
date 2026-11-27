# Clients for the task trackers users connect in their settings. Each one checks
# the credentials and loads the open tasks assigned to the token's owner.
module Trackers
  class Error < StandardError; end

  # A tracker's work item (Jira issue, Trello card, OpenProject work package...).
  # `key` is how the tracker shows it (`PROJ-12`, `#12`); `project_id` is the id
  # of its tracker project (see Project); `updated_at` is ISO 8601 UTC.
  Task = Data.define(:source, :id, :key, :title, :status, :project, :project_id, :url, :updated_at)

  # Where a tracker groups tasks: a Jira project, Trello board, OpenProject
  # project, GitHub/GitLab repository or Linear team. Pulse projects link to one
  # by `task_tracker` + `task_tracker_id` (= `id`).
  Project = Data.define(:id, :name)

  CLIENTS = {
    "jira" => Trackers::Jira,
    "trello" => Trackers::Trello,
    "openproject" => Trackers::OpenProject,
    "github" => Trackers::Github,
    "gitlab" => Trackers::Gitlab,
    "linear" => Trackers::Linear
  }.freeze
  SOURCES = CLIENTS.keys.freeze

  class << self
    # Sends the HTTP requests; tests replace it with a fake.
    attr_writer :transport

    def transport
      @transport ||= Transport.new
    end

    def client(integration)
      return Trackers::Demo.new(integration) if Trackers::Demo.for?(integration)

      CLIENTS.fetch(integration.source).new(integration)
    end
  end
end
