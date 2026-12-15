# Users assigned to a project. Anyone who sees the project sees its members;
# only the organization's admins assign (its users) and remove them.
class Api::ProjectMembersController < Api::BaseController
  before_action :admin!, only: %i[update destroy]

  def index
    project = current_projects.find(params[:project_id])
    admins = current_organization.memberships.admin.pluck(:user_id)
    render json: project.members.includes(:user).order(:created_at).map { project_member_json(it, admins) }
  end

  # PUT /api/projects/:project_id/members/:id {permission?}; :id is the user id.
  def update
    project = current_organization.projects.find(params[:project_id])
    user = current_organization.users.find(params[:id])
    permission = params[:permission] || "developer"
    unless ProjectMember::PERMISSIONS.include?(permission)
      bad_request!("permission must be one of: #{ProjectMember::PERMISSIONS.join(", ")}")
    end

    member = ProjectMember.find_or_initialize_by(project:, user:)
    member.update!(permission:)
    render json: project_member_json(member, current_organization.memberships.admin.pluck(:user_id))
  end

  def destroy
    project = current_organization.projects.find(params[:project_id])
    ProjectMember.where(project_id: project.id, user_id: params[:id]).delete_all
    head :no_content
  end

  private
    # `admins`: the ids of the organization's admins.
    def project_member_json(member, admins)
      member.as_json(only: %i[project_id user_id permission created_at])
        .merge(user: member.user.as_json(only: %i[id name email]).merge(admin: admins.include?(member.user_id)))
    end
end
