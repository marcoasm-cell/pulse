# GitHub issues assigned to the token's owner, across all their repositories.
# For GitHub Enterprise Server the URL is `https://<host>/api/v3`.
class Trackers::Github < Trackers::Client
  DEFAULT_URL = "https://api.github.com".freeze

  def account
    get("/user")["login"]
  end

  def tasks
    issues = get("/issues", filter: "assigned", state: "open", sort: "updated", per_page: LIMIT)
    # The issues API also returns pull requests.
    issues.reject { |i| i.key?("pull_request") }.map do |i|
      task(id: i["id"].to_s, key: "##{i["number"]}", title: i["title"], status: i["state"],
        project: i.dig("repository", "full_name"), project_id: i.dig("repository", "id"), url: i["html_url"], updated_at: i["updated_at"])
    end
  end

  # The repositories the user owns, collaborates on or can see through an
  # organization, most recently updated first.
  def projects
    repos = get("/user/repos", sort: "updated", per_page: LIMIT)
    repos.map { |r| project(id: r["id"], name: r["full_name"]) }
  end

  private
    def auth_headers
      { "Authorization" => "Bearer #{@token}", "Accept" => "application/vnd.github+json" }
    end
end
