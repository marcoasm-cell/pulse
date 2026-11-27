# Sets a Pulse task's fields from the request (Api::TasksController,
# Api::ProjectTasksController).
module TaskAttributes
  private
    # {title?, description?, status?, assignee_id?}: only the keys present are
    # changed; 400 on invalid values.
    def assign_task_attributes(task)
      task.title = params[:title].to_s if params.key?(:title)
      task.description = params[:description].to_s if params.key?(:description)
      if params.key?(:status)
        status = params[:status].to_s
        bad_request!("status must be one of: #{Task::STATUSES.join(", ")}") unless Task::STATUSES.include?(status)
        task.status = status
      end
      task.assignee_id = params[:assignee_id].presence if params.key?(:assignee_id)
      bad_request!(task.errors.full_messages.to_sentence) unless task.valid?
    end
end
