# gitlab.com or a self-hosted GitLab.
class GitHosts::Gitlab < GitHosts::Client
  DEFAULT_URL = "https://gitlab.com".freeze
  # GitLab takes a personal access token with any username; this is the documented one.
  GIT_USERNAME = "oauth2".freeze

  # The commit email the user picked in GitLab (possibly its private noreply
  # one), else their primary email.
  def owner
    user = get("/api/v4/user")
    Owner.new(account: user["username"], name: user["name"].presence || user["username"],
      email: user["commit_email"].presence || user["email"].presence || user["public_email"].presence)
  end

  private
    def auth_headers
      { "PRIVATE-TOKEN" => @token }
    end
end
