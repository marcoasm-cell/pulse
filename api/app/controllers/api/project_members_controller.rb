# Users assigned to a project. Anyone who sees the project sees its members;
# only admins assign and remove them.
class Api::ProjectMembersController < Api::BaseController
  before_action :admin!, only: %i[update destroy]

  def index
    project = current_projects.find(params[:project_id])
    render json: project.members.includes(:user).order(:created_at).map { member_json(it) }
  end

  # PUT /api/projects/:project_id/members/:id {permission?}; :id is the user id.
  def update
    project = Project.find(params[:project_id])
    user = User.find(params[:id])
    permission = params[:permission] || "developer"
    unless ProjectMember::PERMISSIONS.include?(permission)
      bad_request!("permission must be one of: #{ProjectMember::PERMISSIONS.join(", ")}")
    end

    member = ProjectMember.find_or_initialize_by(project:, user:)
    member.update!(permission:)
    render json: member_json(member)
  end

  def destroy
    ProjectMember.where(project_id: params[:project_id], user_id: params[:id]).delete_all
    head :no_content
  end

  private
    def member_json(member)
      member.as_json(only: %i[project_id user_id permission created_at])
        .merge(user: member.user.as_json(only: %i[id name email admin]))
    end
end
