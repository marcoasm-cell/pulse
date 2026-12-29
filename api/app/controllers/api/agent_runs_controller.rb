class Api::AgentRunsController < Api::BaseController
  # GET ?project_id=&task_id=&status=&exclude_status=&open=&limit=; statuses are
  # comma-separated. With open=true, only runs that still need attention: queued
  # or running ones, and agent runs waiting for review. Finished command,
  # terminal and promote runs aren't reviewed, so they'd otherwise never leave.
  def index
    runs = current_runs.order(created_at: :desc).limit((params[:limit] || 50).to_i.clamp(1, 500))
    runs = runs.where(project_id: params[:project_id]) if params[:project_id].present?
    runs = runs.where(task_id: params[:task_id]) if params[:task_id].present?
    runs = runs.where(status: params[:status].to_s.split(",")) if params[:status].present?
    runs = runs.where.not(status: params[:exclude_status].to_s.split(",")) if params[:exclude_status].present?
    if ActiveModel::Type::Boolean.new.cast(params[:open])
      runs = runs.where(status: %w[queued running]).or(runs.agent.where(status: AgentRun::REVIEWABLE))
    end
    render json: runs
  end

  def show
    render json: current_runs.find(params[:id])
  end

  # GET: what the run changed, from its commit in the project's repository:
  # {commit_sha, url, additions, deletions, files: [{path, old_path, status,
  # additions, deletions, binary, too_large, patch}]}. 404 without a commit.
  def diff
    run = current_runs.find(params[:id])
    not_found!("run made no commit") unless run.commit_sha
    project = run.project
    conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?

    begin
      diff = CommitDiff.for(project, run.commit_sha)
    rescue Git::Error => e
      conflict!("cannot read the run's commit: #{e.message}")
    end
    # Held changes are only in Pulse's clone.
    url = GitHosts.commit_url(project, run.commit_sha) unless run.held?
    render json: { commit_sha: run.commit_sha, url:, **diff.as_json }
  end

  # POST {project_id, prompt, parent_run_id?, task_id?, provider?, model?,
  # images?: [{content_type, data}]}, data base64 (or a data: URL). With task_id,
  # the run works on that Pulse task (of the same project) and moves it along.
  # The images are given to the agent as files with the prompt.
  def create
    prompt = params.require(:prompt).to_s.strip
    bad_request!("prompt is required") if prompt.empty?
    project = current_projects.find_by(id: params.require(:project_id))
    bad_request!("project not found") unless project
    conflict!("project clone failed; re-clone it first") if project.failed?

    # The parent's prompt and outcome are added as context.
    if (parent_id = params[:parent_run_id])
      parent = current_runs.find_by(id: parent_id) or bad_request!("parent run not found")
      bad_request!("parent run belongs to a different project") if parent.project_id != project.id
      bad_request!("parent run is a #{parent.kind} run") unless parent.agent?
    end
    if (task_id = params[:task_id].presence)
      task = project.tasks.find_by(id: task_id) or bad_request!("task not found in this project")
    end

    # Provider and model default to the parent's, so a follow-up can resume its
    # conversation, then to the user's settings (the model only for their
    # preferred provider).
    settings = UserSettings.find(current_user_id)
    provider = params[:provider] || parent&.provider || settings.provider
    bad_request!("provider must be one of: #{UserSettings::PROVIDERS.join(", ")}") unless UserSettings::PROVIDERS.include?(provider)
    model = string_param(:model).presence ||
      (parent.model if parent&.provider == provider) || (settings.model if provider == settings.provider)

    images = image_params
    run = AgentRun.transaction do
      AgentRun.create!(user_id: current_user_id, project:, parent_run: parent, task:, prompt:, provider:, model:,
        private_session: parent&.private_session && parent.user_id == current_user_id || false, image_count: images.size).tap do |r|
        images.each_with_index { |(content_type, data), position| r.images.create!(position:, content_type:, data:) }
      end
    end
    task&.run_created!
    render json: run, status: :created
  end

  # GET: an image attached to the run's prompt, by position (from 0).
  def image
    image = current_runs.find(params[:id]).images.find_by(position: params[:position].to_i) or not_found!("image not found")
    send_data image.data, type: image.content_type, filename: image.filename, disposition: "inline"
  end

  # PATCH {prompt?, model?} while the agent run is queued.
  def update
    changes = {}
    if params.key?(:prompt)
      changes[:prompt] = string_param(:prompt)
      bad_request!("prompt cannot be empty") if changes[:prompt].blank?
    end
    changes[:model] = string_param(:model).presence if params.key?(:model)

    # It would run with their private chat as context.
    if changes.any? && current_runs.where(id: params[:id], private_session: true).where.not(user_id: current_user_id).exists?
      forbidden!("only its user can edit a run started from a chat")
    end

    updated = changes.any? && current_runs.agent.queued.where(id: params[:id]).update_all(changes) == 1
    run = current_runs.find(params[:id])
    conflict!("#{run.kind} runs can't be edited") unless run.agent?
    conflict!("only queued runs can be edited") unless updated || (changes.empty? && run.queued?)
    render json: run
  end

  # Cancels a queued run, or stops a running one.
  def cancel
    if current_runs.queued.where(id: params[:id]).update_all(status: "cancelled", finished_at: Time.current) == 1
      return render json: current_runs.find(params[:id])
    end

    run = current_runs.find(params[:id])
    conflict!("run is already #{run.status}") unless run.running?
    cancel = Pulse.running[run.id] or conflict!("run is not running in this process")
    cancel.set
    render json: run, status: :accepted
  end

  # POST {status: "reviewed" | "rejected"} on a completed, held or failed agent
  # run. Reviewing a held one pushes its changes to dev; rejecting it drops them.
  def review
    status = params.require(:status).to_s
    bad_request!("status must be reviewed or rejected") unless %w[reviewed rejected].include?(status)
    if (held = current_runs.agent.held.find_by(id: params[:id]))
      begin
        return render json: status == "reviewed" ? HeldRun.approve(held) : HeldRun.discard(held)
      rescue HeldRun::Error, Git::Error => e
        conflict!(e.message)
      end
    end
    if current_runs.agent.where(id: params[:id], status: AgentRun::REVIEWABLE - %w[held]).update_all(status:) == 1
      run = current_runs.find(params[:id])
      run.task&.run_reviewed!(run)
      return render json: run
    end

    run = current_runs.find(params[:id])
    conflict!("#{run.kind} runs aren't reviewed") unless run.agent?
    conflict!("run is #{run.status}, only completed, held or failed runs can be reviewed")
  end

  def destroy
    run = current_runs.find(params[:id])
    if current_runs.where(id: run.id).where.not(status: "running").delete_all == 1
      HeldRun.drop_branch(run) if run.held?
      return head :no_content
    end

    conflict!("run is in progress; cancel it first")
  end

  private
    # The `images` param as [content_type, bytes] pairs.
    def image_params
      images = params[:images]
      return [] if images.blank?

      bad_request!("images must be a list") unless images.is_a?(Array)
      bad_request!("at most #{AgentRunImage::MAX_COUNT} images") if images.size > AgentRunImage::MAX_COUNT
      images.map do |image|
        bad_request!("each image needs content_type and data") unless image.is_a?(ActionController::Parameters)
        data = image[:data].to_s
        content_type = image[:content_type].to_s.presence
        # A data: URL carries its own content type.
        if (url = data.match(/\Adata:([^;,]+);base64,/))
          content_type ||= url[1]
          data = url.post_match
        end
        bad_request!("images must be one of: #{AgentRunImage::TYPES.keys.join(", ")}") unless AgentRunImage::TYPES.key?(content_type)
        bytes = begin
          Base64.strict_decode64(data.delete("\r\n"))
        rescue ArgumentError
          bad_request!("image data must be base64")
        end
        bad_request!("image is empty") if bytes.empty?
        bad_request!("images can be at most #{AgentRunImage::MAX_BYTES / 1024 / 1024} MB") if bytes.bytesize > AgentRunImage::MAX_BYTES
        [ content_type, bytes ]
      end
    end
end
