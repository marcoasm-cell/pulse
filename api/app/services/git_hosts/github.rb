# github.com or GitHub Enterprise Server (API at `<instance>/api/v3`).
class GitHosts::Github < GitHosts::Client
  DEFAULT_URL = "https://github.com".freeze
  GIT_USERNAME = "x-access-token".freeze

  # The public email, or else the account's noreply address, which GitHub
  # also credits to it (and accepts when the account keeps its email private).
  def owner
    user = get("/user")
    login = user["login"]
    noreply = "#{user["id"]}+#{login}@users.noreply.#{URI(@web_url).host}" if login && user["id"]
    Owner.new(account: login, name: user["name"].presence || login, email: user["email"].presence || noreply)
  end

  private
    def api_url(web_url)
      web_url == DEFAULT_URL ? "https://api.github.com" : "#{web_url}/api/v3"
    end

    def auth_headers
      { "Authorization" => "Bearer #{@token}", "Accept" => "application/vnd.github+json" }
    end
end
