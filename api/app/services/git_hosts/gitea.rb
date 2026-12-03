# A Gitea or Forgejo instance (Codeberg included). Git logs in as the token's
# owner (GIT_USERNAME nil uses the account).
class GitHosts::Gitea < GitHosts::Client
  def owner
    user = get("/api/v1/user")
    Owner.new(account: user["login"], name: user["full_name"].presence || user["login"], email: user["email"].presence)
  end

  private
    def auth_headers
      { "Authorization" => "token #{@token}" }
    end
end
