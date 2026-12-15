# Opens a web terminal on a project (see TerminalSession): anyone who can see
# the project, while the sandbox is on; only the server's admins (superadmin)
# without it, since the shell would then run as Pulse itself.
class Api::ProjectTerminalsController < Api::BaseController
  # POST → 201 {run, ticket}; connect to /api/terminal/<ticket> within 30 seconds.
  def create
    project = current_projects.find(params[:project_id])
    conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?
    unless Sandbox.enabled? || current_user.superadmin?
      forbidden!("the terminal needs the sandbox ([sandbox] in the config); without it only server admins can open one")
    end

    run, ticket = TerminalSession.open(project, current_user)
    render json: { run:, ticket: }, status: :created
  rescue TerminalSession::Busy => e
    conflict!(e.message)
  rescue Git::Error => e
    conflict!("cannot update the clone: #{e.message}")
  end
end
