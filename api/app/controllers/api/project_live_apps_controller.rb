# A project's live app (see LiveApps): anyone who sees the project starts,
# stops and opens it, while the sandbox is on; only the server's admins
# (superadmin) without it, since the app would then run as Pulse itself.
class Api::ProjectLiveAppsController < Api::BaseController
  before_action :set_project

  # GET → {status, url, enabled, configured, port, commit_sha, error, log, ...}
  def show
    render json: LiveApps.state(@project)
  end

  # POST → 202: starts the app, or restarts it on the latest dev.
  def create
    unless Sandbox.enabled? || current_user.superadmin?
      forbidden!("live apps need the sandbox ([sandbox] in the config); without it only server admins can start one")
    end

    LiveApps.start(@project, current_user)
    render json: LiveApps.state(@project), status: :accepted
  rescue LiveApps::Error => e
    conflict!(e.message)
  end

  # DELETE: stops it.
  def destroy
    LiveApps.stop(@project)
    render json: LiveApps.state(@project.reload)
  end

  # POST → {url}: a one-use link, valid for a minute, that lets the user into the app.
  def open
    app = @project.live_app
    conflict!("the live app isn't running") unless app&.active?

    render json: { url: LiveApps.open_url(app, current_user) }
  end

  private
    def set_project
      @project = current_projects.find(params[:project_id])
    end
end
