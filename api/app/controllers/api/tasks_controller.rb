class Api::TasksController < Api::BaseController
  # GET ?project_id=&status=&exclude_status=&limit=; statuses are comma-separated.
  def index
    tasks = current_tasks.order(created_at: :desc).limit((params[:limit] || 50).to_i.clamp(1, 500))
    tasks = tasks.where(project_id: params[:project_id]) if params[:project_id].present?
    tasks = tasks.where(status: params[:status].to_s.split(",")) if params[:status].present?
    tasks = tasks.where.not(status: params[:exclude_status].to_s.split(",")) if params[:exclude_status].present?
    render json: tasks
  end

  def show
    render json: current_tasks.find(params[:id])
  end

  # POST {project_id, prompt, parent_task_id?, provider?, model?}
  def create
    prompt = params.require(:prompt).to_s.strip
    bad_request!("prompt is required") if prompt.empty?
    project = current_projects.find_by(id: params.require(:project_id))
    bad_request!("project not found") unless project
    conflict!("project clone failed; re-clone it first") if project.failed?

    # The parent's prompt and outcome are added as context.
    if (parent_id = params[:parent_task_id])
      parent = current_tasks.find_by(id: parent_id) or bad_request!("parent task not found")
      bad_request!("parent task belongs to a different project") if parent.project_id != project.id
    end

    # Provider and model default to the user's settings (the model only for
    # their preferred provider).
    settings = UserSettings.find(current_user_id)
    provider = params[:provider] || settings.provider
    bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
    model = string_param(:model).presence || (settings.model if provider == settings.provider)

    task = Task.create!(user_id: current_user_id, project:, parent_task: parent, prompt:, provider:, model:)
    render json: task, status: :created
  end

  # PATCH {prompt?, model?} while the task is queued.
  def update
    changes = {}
    if params.key?(:prompt)
      changes[:prompt] = string_param(:prompt)
      bad_request!("prompt cannot be empty") if changes[:prompt].blank?
    end
    changes[:model] = string_param(:model).presence if params.key?(:model)

    updated = changes.any? && current_tasks.queued.where(id: params[:id]).update_all(changes) == 1
    task = current_tasks.find(params[:id])
    conflict!("only queued tasks can be edited") unless updated || (changes.empty? && task.queued?)
    render json: task
  end

  # Cancels a queued task, or stops a running one.
  def cancel
    if current_tasks.queued.where(id: params[:id]).update_all(status: "cancelled", finished_at: Time.current) == 1
      return render json: current_tasks.find(params[:id])
    end

    task = current_tasks.find(params[:id])
    conflict!("task is already #{task.status}") unless task.running?
    cancel = Pulse.running[task.id] or conflict!("task is not running in this process")
    cancel.set
    render json: task, status: :accepted
  end

  # POST {status: "reviewed" | "rejected"} on a completed or failed task.
  def review
    status = params.require(:status).to_s
    bad_request!("status must be reviewed or rejected") unless %w[reviewed rejected].include?(status)
    if current_tasks.where(id: params[:id], status: Task::REVIEWABLE).update_all(status:) == 1
      return render json: current_tasks.find(params[:id])
    end

    task = current_tasks.find(params[:id])
    conflict!("task is #{task.status}, only completed or failed tasks can be reviewed")
  end

  def destroy
    return head :no_content if current_tasks.where(id: params[:id]).where.not(status: "running").delete_all == 1

    current_tasks.find(params[:id])
    conflict!("task is running; cancel it first")
  end
end
