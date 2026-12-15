# A Gitea or Forgejo instance (Codeberg included). Git logs in as the token's
# owner (GIT_USERNAME nil uses the account).
class GitHosts::Gitea < GitHosts::Client
  def owner
    user = get("/api/v1/user")
    Owner.new(account: user["login"], name: user["full_name"].presence || user["login"], email: user["email"].presence)
  end

  private
    def new_repo(name, private:)
      repo = post("/api/v1/user/repos", { name:, private:, auto_init: true, default_branch: Project::BASE_BRANCH })
      { url: repo["clone_url"], full_name: repo["full_name"], branch: repo["default_branch"].presence || Project::BASE_BRANCH }
    end

    def create_work_branch(repo)
      post("/api/v1/repos/#{repo[:full_name]}/branches",
        { new_branch_name: Project::WORK_BRANCH, old_branch_name: repo[:branch] })
    end

    def auth_headers
      { "Authorization" => "token #{@token}" }
    end
end
