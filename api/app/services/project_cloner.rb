# Clones a project's repository in the background on `dev` and marks the
# project `ready` (or `failed`) when done. A repository without `dev` is cloned
# on `main`, and `dev` is created from it and pushed.
class ProjectCloner
  WORK = Project::WORK_BRANCH
  BASE = Project::BASE_BRANCH

  # Which of `dev` / `main` the repository has. Fails when it can't be reached
  # with these credentials or has neither.
  def self.remote_branches(url, auth)
    root = Pulse.settings.projects_dir
    FileUtils.mkdir_p(root)
    found = [ WORK, BASE ].select { |branch| Git.remote_branch_exists?(root, url, branch, auth) }
    raise Git::Error, "repository has neither a '#{WORK}' nor a '#{BASE}' branch" if found.empty?

    found
  end

  def self.start(project)
    Thread.new do
      new(project).run
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  def initialize(project)
    @project = project
  end

  def run
    clone
    @project.update!(status: "ready", branch: WORK, error: nil)
  rescue => e
    Rails.logger.warn("clone failed: project_id=#{@project.id} error=#{e.message}")
    @project.update!(status: "failed", error: e.message)
  end

  private
    def clone
      auth = @project.user.git_auth_for(@project.repo_url)
      url = @project.repo_url
      dest = @project.dir
      root = Pulse.settings.projects_dir
      FileUtils.rm_rf(dest)

      if self.class.remote_branches(url, auth).include?(WORK)
        Git.clone(root, url, WORK, dest, auth)
      else
        Git.clone(root, url, BASE, dest, auth)
        create_work_branch(url, dest, auth)
      end
      Rails.logger.info("project cloned: project_id=#{@project.id} branch=#{WORK}")
    rescue
      FileUtils.rm_rf(dest)
      raise
    end

    # Creates `dev` from `main` and pushes it. If someone created `dev` on the
    # remote meanwhile, uses theirs.
    def create_work_branch(url, dest, auth)
      Git.create_branch(dest, WORK, auth)
      Rails.logger.info("created #{WORK} from #{BASE}: project_id=#{@project.id}")
    rescue Git::Error
      raise unless Git.remote_branch_exists?(dest, url, WORK, auth)

      Git.sync(dest, WORK, auth)
    end
end
