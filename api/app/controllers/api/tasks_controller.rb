# Tasks: Pulse's own (stored, in the projects the user can see) and those
# assigned to the user in the trackers they connected (loaded live).
class Api::TasksController < Api::BaseController
  include TaskAttributes

  # GET ?source= (comma-separated; `pulse` for Pulse's own) → {tasks, errors}:
  # every source's open tasks, most recently updated first, and `{source, error}`
  # for the trackers that failed. Pulse tasks are those of the user's projects
  # that aren't done, whoever they're assigned to.
  def index
    sources = params[:source].to_s.split(",").presence
    integrations = current_integrations.order(:source)
    integrations = integrations.where(source: sources) if sources
    clients = integrations.map(&:client)

    threads = integrations.zip(clients).map do |integration, client|
      source = integration.source
      Thread.new do
        Rails.application.executor.wrap { { source:, tasks: client.tasks } }
      rescue Trackers::Error => e
        { source:, error: e.message }
      rescue => e
        Rails.logger.error("load #{source} tasks: #{e.class}: #{e.message}")
        { source:, error: "unexpected response" }
      end
    end
    results = ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.map(&:value) }
    tasks = results.flat_map { |r| r[:tasks] || [] }.map(&:to_h)
    tasks += pulse_tasks if sources.nil? || sources.include?("pulse")

    render json: {
      tasks: tasks.sort_by { |t| t[:updated_at].to_s }.reverse,
      errors: results.select { |r| r[:error] }
    }
  end

  def show
    render json: current_tasks.find(params[:id])
  end

  # PATCH {title?, description?, status?, assignee_id?}
  def update
    task = current_tasks.find(params[:id])
    assign_task_attributes(task)
    task.save!
    render json: task
  end

  # The creator, the project's owner or an admin; its runs are kept.
  def destroy
    task = current_tasks.find(params[:id])
    unless task.creator_id == current_user_id || task.project.user_id == current_user_id || admin?
      forbidden!("only the task's creator, the project's owner or an admin can delete it")
    end
    task.destroy!
    head :no_content
  end

  private
    def current_tasks
      Task.where(project_id: current_projects.select(:id))
    end

    # In the same shape as the trackers' tasks (Trackers::Task), plus the assignee.
    def pulse_tasks
      current_tasks.not_done.includes(:project, :assignee).map do |t|
        {
          source: "pulse", id: t.id.to_s, key: "##{t.id}", title: t.title, status: t.status,
          project: t.project.name, project_id: t.project_id.to_s, url: "/tasks/#{t.id}",
          updated_at: t.updated_at.utc.iso8601, assignee: t.assignee&.slice(:id, :name, :email)
        }
      end
    end
end
