class Api::ProjectsController < Api::BaseController
  def index
    render json: current_projects.order(created_at: :desc)
  end

  def show
    render json: current_projects.find(params[:id])
  end

  # POST {name, repo_url}: checks the repository is reachable, then clones it
  # in the background.
  def create
    name = params.require(:name).to_s.strip
    url = params.require(:repo_url).to_s.strip
    bad_request!("name is required") if name.empty?
    unless url.start_with?("https://", "ssh://", "git@")
      bad_request!("repo_url must be an https://, ssh:// or git@ URL")
    end
    repo_name = Project.repo_name(url) or bad_request!("can't get a repository name from repo_url")
    taken = "folder '#{repo_name}' is already used by another project"
    conflict!(taken) if Project.repo_name_taken?(repo_name)

    # Check access (and that there's a dev or main branch) before saving.
    begin
      ProjectCloner.remote_branches(url, UserSettings.find(current_user_id).git_auth)
    rescue Git::Error => e
      bad_request!("cannot access repository: #{e.message}")
    end

    project = begin
      Project.create!(user_id: current_user_id, name:, repo_url: url, repo_name:)
    rescue ActiveRecord::RecordNotUnique
      conflict!(taken)
    end
    ProjectCloner.start(project)
    render json: project, status: :accepted
  end

  # PATCH {name}
  def update
    project = managed_project
    name = params.require(:name).to_s.strip
    bad_request!("name is required") if name.empty?
    project.update!(name:)
    render json: project
  end

  # Retries cloning a project whose clone failed.
  def reclone
    project = managed_project
    conflict!("project is #{project.status}, only failed projects can be re-cloned") unless project.failed?

    project.update!(status: "cloning", error: nil)
    ProjectCloner.start(project)
    render json: project, status: :accepted
  end

  # Removes the project, its tasks and its clone.
  def destroy
    project = managed_project
    conflict!("project has a running task; cancel it first") if project.tasks.running.exists?

    project.delete
    FileUtils.rm_rf(project.dir)
    head :no_content
  end

  private
    def managed_project
      current_projects.find(params[:id]).tap do |project|
        forbidden!("only the owner or an admin can change this project") unless current_user.manages?(project)
      end
    end
end
