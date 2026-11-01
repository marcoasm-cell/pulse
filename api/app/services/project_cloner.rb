# Clones a project's repository in the background and marks the project
# `ready` (or `failed`) when done.
class ProjectCloner
  # The preferred branches the repository has, in order of preference. Fails
  # when the repository can't be reached with these credentials.
  def self.remote_branches(url, auth)
    root = Pulse.settings.projects_dir
    FileUtils.mkdir_p(root)
    found = Project::BRANCH_PREFERENCE.select { |branch| Git.remote_branch_exists?(root, url, branch, auth) }
    raise Git::Error, "repository has neither a 'dev' nor a 'main' branch" if found.empty?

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
    branch = clone
    @project.update!(status: "ready", branch:, error: nil)
  rescue => e
    Rails.logger.warn("clone failed: project_id=#{@project.id} error=#{e.message}")
    @project.update!(status: "failed", error: e.message)
  end

  private
    # Clones `dev`, falling back to `main` when there's no `dev` or it can't be cloned.
    def clone
      auth = @project.user.settings.git_auth
      dest = @project.dir
      last_error = nil

      self.class.remote_branches(@project.repo_url, auth).each do |branch|
        FileUtils.rm_rf(dest)
        begin
          Git.clone(Pulse.settings.projects_dir, @project.repo_url, branch, dest, auth)
          Rails.logger.info("project cloned: project_id=#{@project.id} branch=#{branch}")
          return branch
        rescue Git::Error => e
          Rails.logger.warn("clone branch failed: project_id=#{@project.id} branch=#{branch} error=#{e.message}")
          last_error = e
        end
      end
      FileUtils.rm_rf(dest)
      raise last_error
    end
end
