# A project's Pulse tasks (`/api/projects/{id}/tasks`).
class Api::ProjectTasksController < Api::BaseController
  include TaskAttributes

  # GET ?status= (comma-separated) → every task of the project, by status then
  # most recently updated.
  def index
    tasks = project.tasks.includes(:assignee).board_order
    tasks = tasks.where(status: params[:status].to_s.split(",")) if params[:status].present?
    render json: tasks
  end

  # POST {title, description?, status?, assignee_id?}
  def create
    task = project.tasks.new(creator_id: current_user_id)
    assign_task_attributes(task)
    task.save!
    render json: task, status: :created
  end

  private
    def project
      @project ||= current_projects.find(params[:project_id])
    end
end
