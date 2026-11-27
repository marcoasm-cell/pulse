# GitLab (gitlab.com or self-hosted) issues assigned to the token's owner.
class Trackers::Gitlab < Trackers::Client
  DEFAULT_URL = "https://gitlab.com".freeze

  def account
    get("/api/v4/user")["username"]
  end

  def tasks
    issues = get("/api/v4/issues", scope: "assigned_to_me", state: "opened", order_by: "updated_at", per_page: LIMIT)
    issues.map do |i|
      # `references.full` is e.g. `group/project#12`.
      task(id: i["id"].to_s, key: "##{i["iid"]}", title: i["title"], status: i["state"],
        project: i.dig("references", "full")&.sub(/#\d+\z/, ""), project_id: i["project_id"], url: i["web_url"], updated_at: i["updated_at"])
    end
  end

  # The projects the user is a member of, most recently active first.
  def projects
    list = get("/api/v4/projects", membership: true, archived: false, simple: true, order_by: "last_activity_at", per_page: LIMIT)
    list.map { |p| project(id: p["id"], name: p["path_with_namespace"]) }
  end

  private
    def auth_headers
      { "PRIVATE-TOKEN" => @token }
    end
end
