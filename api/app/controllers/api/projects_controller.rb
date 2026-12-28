class Api::ProjectsController < Api::BaseController
  def index
    render json: current_projects.order(created_at: :desc)
  end

  def show
    render json: current_projects.find(params[:id])
  end

  # POST {name, repo_url, git_host_id?, task_tracker?, task_tracker_id?}: checks
  # the repository is reachable, then clones it in the background. git_host_id
  # is the connection whose token it uses; without it, the one connected for the
  # repository's host (when there's exactly one), and null for none.
  #
  # With create_repo: true, repo_name and git_host_id instead of repo_url, it
  # first creates a new repository called repo_name in that git host's account
  # (private unless private is false), with `main` and `dev` branches.
  def create
    name = params.require(:name).to_s.strip
    bad_request!("name is required") if name.empty?
    new_repo = ActiveModel::Type::Boolean.new.cast(params[:create_repo])
    if new_repo
      git_host = git_host_param(current_user) or bad_request!("git_host_id is required to create a repository")
      repo_name = params.require(:repo_name).to_s.strip
      unless Project.repo_name(repo_name) == repo_name
        bad_request!("repo_name can only have letters, digits and _.- and can't start with a dot")
      end
      # Where it will be, to validate the project before creating anything.
      url = "#{git_host.origin}/#{git_host.account}/#{repo_name}.git"
    else
      url = params.require(:repo_url).to_s.strip
      unless url.start_with?("https://", "ssh://", "git@")
        bad_request!("repo_url must be an https://, ssh:// or git@ URL")
      end
      repo_name = Project.repo_name(url) or bad_request!("can't get a repository name from repo_url")
    end
    taken = "folder '#{repo_name}' is already used by another project"
    conflict!(taken) if Project.repo_name_taken?(repo_name)
    project = Project.new(organization: current_organization, user_id: current_user_id, name:, repo_url: url,
      repo_name:, **task_tracker_params)
    # git_host is only set (and required) for a new repository.
    project.git_host = git_host || (params.key?(:git_host_id) ? git_host_param(current_user) : default_git_host(url))
    bad_request!(project.errors.full_messages.to_sentence) unless project.valid?

    project.repo_url = create_repo!(project.git_host, repo_name) if new_repo
    check_access!(project)

    begin
      project.save!
    rescue ActiveRecord::RecordNotUnique
      conflict!(taken)
    end
    ProjectCloner.start(project)
    render json: project, status: :accepted
  end

  # PATCH {name?, git_host_id?, commands?, verify_command?, databases?,
  # live_setup?, live_start?, live_public?, task_tracker?, task_tracker_id?}: verify_command is
  # run on an agent's changes before they're pushed; commands ([{name, command}]) replaces the
  # project's commands; databases (["postgres", "mysql"]) its temporary
  # databases; live_setup and live_start how its live app starts, and
  # live_public whether anyone with its address gets in. Renames the
  # project, switches the git host it uses (one of the owner's, checked against
  # the repository; null for none) and/or links it to a tracker project; a null
  # or empty task_tracker unlinks it.
  def update
    project = managed_project
    if params.key?(:name)
      project.name = params[:name].to_s.strip
      bad_request!("name is required") if project.name.empty?
    end
    project.git_host = git_host_param(project.user) if params.key?(:git_host_id)
    if params.key?(:commands)
      list = params[:commands]
      bad_request!("commands must be a list of {name, command}") unless list.nil? || list.is_a?(Array)
      project.commands = list
    end
    if params.key?(:databases)
      list = params[:databases]
      bad_request!("databases must be a list of postgres and/or mysql") unless list.nil? || list.is_a?(Array)
      project.databases = list
      if project.databases.any? && !Sandbox.enabled?
        bad_request!("temporary databases need the sandbox ([sandbox] in the config)")
      end
    end
    project.verify_command = params[:verify_command] if params.key?(:verify_command)
    project.live_setup = params[:live_setup] if params.key?(:live_setup)
    project.live_start = params[:live_start] if params.key?(:live_start)
    if params.key?(:live_public)
      project.live_public = ActiveModel::Type::Boolean.new.cast(params[:live_public]) || false
    end
    project.assign_attributes(task_tracker_params) if params.key?(:task_tracker)
    bad_request!(project.errors.full_messages.to_sentence) unless project.valid?
    check_access!(project) if project.git_host_id_changed?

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

  # Removes the project, its runs, its clone, its sandbox home and its live app.
  def destroy
    project = managed_project
    conflict!("project has a run in progress; cancel it first") if project.agent_runs.running.exists?
    conflict!("its live app is still stopping; try again in a moment") unless LiveApps.stop(project)

    project.delete
    FileUtils.rm_rf(project.dir)
    FileUtils.rm_rf(Sandbox.home_for(project))
    FileUtils.rm_rf(LiveApps.dir_for(project))
    head :no_content
  end

  private
    # The git host named by git_host_id, one of `owner`'s in the organization; nil for null.
    def git_host_param(owner)
      id = params[:git_host_id].presence or return
      owner.git_hosts.find_by(id:, organization_id: current_organization.id) or bad_request!("git host #{id} not found")
    end

    # The user's only connection in the organization for the repository's host, if any.
    def default_git_host(url)
      hosts = GitHosts.for_url(current_user, current_organization, url).to_a
      if hosts.many?
        bad_request!("#{hosts.first.host} has #{hosts.size} git hosts connected; choose one with git_host_id")
      end
      hosts.first
    end

    # Creates the repository on the git host; its HTTPS clone URL.
    def create_repo!(git_host, repo_name)
      keep_private = ActiveModel::Type::Boolean.new.cast(params.fetch(:private, true)) != false
      url = git_host.client.create_repo(repo_name, private: keep_private)
      bad_request!("#{git_host.host} didn't return the new repository's URL") unless GitHosts.origin(url) == git_host.origin

      url
    rescue Trackers::Error => e
      bad_request!("could not create the repository on #{git_host.host}: #{e.message}")
    end

    # Checks the project's credentials reach the repository (and that it has a
    # dev or main branch).
    def check_access!(project)
      ProjectCloner.remote_branches(project.repo_url, project.git_auth)
    rescue Git::Error => e
      host = GitHosts.origin(project.repo_url)&.delete_prefix("https://")
      hint = "; connect #{host} in Settings → Git hosts" if host && !project.git_host
      bad_request!("cannot access repository: #{e.message}#{hint}")
    end

    # A blank task_tracker leaves the project unlinked.
    def task_tracker_params
      task_tracker = params[:task_tracker].to_s.strip.presence
      { task_tracker:, task_tracker_id: task_tracker && params[:task_tracker_id].to_s.strip.presence }
    end

    def managed_project
      current_projects.find(params[:id]).tap do |project|
        forbidden!("only the owner or an admin can change this project") unless project.user_id == current_user_id || admin?
      end
    end
end
