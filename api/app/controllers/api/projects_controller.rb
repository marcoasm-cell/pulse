class Api::ProjectsController < Api::BaseController
  def index
    render json: current_projects.order(created_at: :desc)
  end

  def show
    render json: current_projects.find(params[:id])
  end

  # POST {name, repo_url, task_tracker?, task_tracker_id?}: checks the repository
  # is reachable, then clones it in the background.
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
    project = Project.new(user_id: current_user_id, name:, repo_url: url, repo_name:, **task_tracker_params)
    bad_request!(project.errors.full_messages.to_sentence) unless project.valid?

    # Check access (and that there's a dev or main branch) before saving.
    auth = current_user.git_auth_for(url)
    begin
      ProjectCloner.remote_branches(url, auth)
    rescue Git::Error => e
      host = GitHosts.origin(url)&.delete_prefix("https://")
      hint = "; connect #{host} in Settings → Git hosts" if host && auth == Git::NO_AUTH
      bad_request!("cannot access repository: #{e.message}#{hint}")
    end

    begin
      project.save!
    rescue ActiveRecord::RecordNotUnique
      conflict!(taken)
    end
    ProjectCloner.start(project)
    render json: project, status: :accepted
  end

  # PATCH {name?, task_tracker?, task_tracker_id?}: renames the project and/or
  # links it to a tracker project; a null or empty task_tracker unlinks it.
  def update
    project = managed_project
    if params.key?(:name)
      project.name = params[:name].to_s.strip
      bad_request!("name is required") if project.name.empty?
    end
    project.assign_attributes(task_tracker_params) if params.key?(:task_tracker)
    bad_request!(project.errors.full_messages.to_sentence) unless project.valid?

    project.save!
    render json: project
  end

  # The people its tasks can be assigned to: the owner and the members, by name.
  def assignees
    project = current_projects.find(params[:id])
    users = User.where(id: project.user_id).or(User.where(id: project.members.select(:user_id))).order(:name)
    render json: users.map { |u| u.slice(:id, :name, :email) }
  end

  # Retries cloning a project whose clone failed.
  def reclone
    project = managed_project
    conflict!("project is #{project.status}, only failed projects can be re-cloned") unless project.failed?

    project.update!(status: "cloning", error: nil)
    ProjectCloner.start(project)
    render json: project, status: :accepted
  end

  # Removes the project, its runs and its clone.
  def destroy
    project = managed_project
    conflict!("project has a run in progress; cancel it first") if project.agent_runs.running.exists?

    project.delete
    FileUtils.rm_rf(project.dir)
    head :no_content
  end

  private
    # A blank task_tracker leaves the project unlinked.
    def task_tracker_params
      task_tracker = params[:task_tracker].to_s.strip.presence
      { task_tracker:, task_tracker_id: task_tracker && params[:task_tracker_id].to_s.strip.presence }
    end

    def managed_project
      current_projects.find(params[:id]).tap do |project|
        forbidden!("only the owner or an admin can change this project") unless current_user.manages?(project)
      end
    end
end
