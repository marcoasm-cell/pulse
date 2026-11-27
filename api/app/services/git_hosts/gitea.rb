# A Gitea or Forgejo instance (Codeberg included). Git logs in as the token's
# owner (GIT_USERNAME nil uses the account).
class GitHosts::Gitea < GitHosts::Client
  def account
    get("/api/v1/user")["login"]
  end

  private
    def auth_headers
      { "Authorization" => "token #{@token}" }
    end
end
