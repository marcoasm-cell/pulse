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
    def new_repo(name, private:)
      repo = post("/api/v4/projects", { name:, path: name, visibility: private ? "private" : "public",
        initialize_with_readme: true, default_branch: Project::BASE_BRANCH })
      { url: repo["http_url_to_repo"], id: repo["id"], branch: repo["default_branch"].presence || Project::BASE_BRANCH }
    end

    def create_work_branch(repo)
      post("/api/v4/projects/#{repo[:id]}/repository/branches", { branch: Project::WORK_BRANCH, ref: repo[:branch] })
    end

    def auth_headers
      { "PRIVATE-TOKEN" => @token }
    end
end
