# github.com or GitHub Enterprise Server (API at `<instance>/api/v3`).
class GitHosts::Github < GitHosts::Client
  DEFAULT_URL = "https://github.com".freeze
  GIT_USERNAME = "x-access-token".freeze

  def account
    get("/user")["login"]
  end

  private
    def api_url(web_url)
      web_url == DEFAULT_URL ? "https://api.github.com" : "#{web_url}/api/v3"
    end

    def auth_headers
      { "Authorization" => "Bearer #{@token}", "Accept" => "application/vnd.github+json" }
    end
end
