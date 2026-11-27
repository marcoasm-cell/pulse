# Jira Cloud with the account email and an API token, or Jira Data Center with a
# personal access token (no email).
class Trackers::Jira < Trackers::Client
  JQL = "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC".freeze

  def account
    get("#{api}/myself")["displayName"]
  end

  def tasks
    # Cloud replaced /search with /search/jql.
    data = get("#{api}/search#{"/jql" if cloud?}", jql: JQL, fields: "summary,status,project,updated", maxResults: LIMIT)
    data.fetch("issues").map do |issue|
      fields = issue["fields"]
      task(id: issue["id"], key: issue["key"], title: fields["summary"], status: fields.dig("status", "name"),
        project: fields.dig("project", "name"), project_id: fields.dig("project", "id"), url: "#{@base_url}/browse/#{issue["key"]}", updated_at: fields["updated"])
    end
  end

  def projects
    # Cloud deprecated the unpaginated /project in favour of /project/search.
    list = cloud? ? get("#{api}/project/search", maxResults: LIMIT, orderBy: "name").fetch("values") : get("#{api}/project")
    sorted(list.first(LIMIT).map { |p| project(id: p["id"], name: "#{p["name"]} (#{p["key"]})") })
  end

  private
    def cloud?
      @username.present?
    end

    def api
      cloud? ? "/rest/api/3" : "/rest/api/2"
    end

    def auth_headers
      { "Authorization" => cloud? ? basic(@username, @token) : "Bearer #{@token}" }
    end
end
