# Linear with a personal API key; tasks are the assigned issues that aren't
# completed or canceled.
class Trackers::Linear < Trackers::Client
  DEFAULT_URL = "https://api.linear.app".freeze
  QUERY = <<~GRAPHQL.freeze
    query($first: Int!) {
      viewer {
        assignedIssues(first: $first, orderBy: updatedAt,
                       filter: { state: { type: { nin: ["completed", "canceled"] } } }) {
          nodes { id identifier title url updatedAt state { name } team { id name } }
        }
      }
    }
  GRAPHQL

  def account
    graphql("query { viewer { name } }").dig("viewer", "name")
  end

  def tasks
    graphql(QUERY, first: LIMIT).dig("viewer", "assignedIssues", "nodes").map do |i|
      task(id: i["id"], key: i["identifier"], title: i["title"], status: i.dig("state", "name"),
        project: i.dig("team", "name"), project_id: i.dig("team", "id"), url: i["url"], updated_at: i["updatedAt"])
    end
  end

  # The teams, which is what tasks are grouped by.
  def projects
    nodes = graphql("query($first: Int!) { teams(first: $first) { nodes { id name } } }", first: LIMIT).dig("teams", "nodes")
    sorted(nodes.map { |t| project(id: t["id"], name: t["name"]) })
  end

  private
    def graphql(query, **variables)
      data = post("/graphql", { query:, variables: })
      raise Trackers::Error, data["errors"].map { |e| e["message"] }.join("; ") if data["errors"].present?
      data["data"]
    end

    # Personal API keys are sent as they are, without `Bearer`.
    def auth_headers
      { "Authorization" => @token }
    end
end
