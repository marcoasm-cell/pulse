# gitlab.com or a self-hosted GitLab.
class GitHosts::Gitlab < GitHosts::Client
  DEFAULT_URL = "https://gitlab.com".freeze
  # GitLab takes a personal access token with any username; this is the documented one.
  GIT_USERNAME = "oauth2".freeze

  def account
    get("/api/v4/user")["username"]
  end

  private
    def auth_headers
      { "PRIVATE-TOKEN" => @token }
    end
end
