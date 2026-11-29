# Runs one of a project's commands (Project#commands): anyone who can see the
# project queues it, like an agent run (see AgentRunner).
class Api::ProjectCommandsController < Api::BaseController
  # POST → 201 with the queued run, of kind `command`.
  def run
    project = current_projects.find(params[:project_id])
    conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?
    line = project.command_line(params[:name]) or not_found!("no command #{params[:name].inspect}")

    run = AgentRun.create!(user_id: current_user_id, project:, kind: "command", command_name: params[:name], prompt: line)
    render json: run, status: :created
  end
end
