# OpenProject (cloud or self-hosted) with an API key; tasks are the open work
# packages assigned to the user.
class Trackers::OpenProject < Trackers::Client
  FILTERS = [
    { assignee: { operator: "=", values: [ "me" ] } },
    { status: { operator: "o", values: [] } }
  ].to_json.freeze

  def account
    get("/api/v3/users/me")["name"]
  end

  def tasks
    data = get("/api/v3/work_packages", filters: FILTERS, sortBy: [ %w[updatedAt desc] ].to_json, pageSize: LIMIT)
    data.dig("_embedded", "elements").map do |wp|
      links = wp["_links"]
      task(id: wp["id"].to_s, key: "##{wp["id"]}", title: wp["subject"], status: links.dig("status", "title"),
        project: links.dig("project", "title"), project_id: links.dig("project", "href")&.split("/")&.last, url: "#{@base_url}/work_packages/#{wp["id"]}", updated_at: wp["updatedAt"])
    end
  end

  # The active projects.
  def projects
    filters = [ { active: { operator: "=", values: [ "t" ] } } ].to_json
    data = get("/api/v3/projects", filters:, sortBy: [ %w[name asc] ].to_json, pageSize: LIMIT)
    sorted(data.dig("_embedded", "elements").map { |p| project(id: p["id"], name: p["name"]) })
  end

  private
    def auth_headers
      { "Authorization" => basic("apikey", @token) }
    end
end
