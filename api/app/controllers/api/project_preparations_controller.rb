# Preparing a project for agents (see Preparation): anyone who sees it sees how
# it went; its owner and the admins change the commands and run them.
class Api::ProjectPreparationsController < Api::BaseController
  before_action :set_project

  # GET → {languages_command, dependencies_command, test_command, databases,
  # proposal: {the same, notes}, prepared, run}; `run` is the last preparation.
  def show
    render json: Preparation.state(@project)
  end

  # POST {languages_command?, dependencies_command?, test_command?, databases?}
  # → 201 with the state: saves them and queues the run. The test command
  # becomes the project's verify_command once it passes.
  def create
    forbidden!("only the owner or an admin can prepare this project") unless current_user.manages?(@project)
    conflict!("project is #{@project.status}; its repository isn't cloned") unless @project.ready?
    conflict!("it's being prepared already") if @project.agent_runs.prepare.where(status: %w[queued running]).exists?

    @project.languages_command = params[:languages_command]
    @project.dependencies_command = params[:dependencies_command]
    if params.key?(:databases)
      bad_request!("databases must be a list of postgres and/or mysql") unless params[:databases].is_a?(Array)
      @project.databases = params[:databases]
      if @project.databases.any? && !Sandbox.enabled?
        bad_request!("temporary databases need the sandbox ([sandbox] in the config)")
      end
    end
    test_command = params[:test_command].to_s.strip
    if test_command.length > Project::MAX_VERIFY_COMMAND_LENGTH
      bad_request!("test_command can have at most #{Project::MAX_VERIFY_COMMAND_LENGTH} characters")
    end
    bad_request!(@project.errors.full_messages.to_sentence) unless @project.valid?
    steps = Preparation.steps(@project, test_command)
    bad_request!("there's nothing to run: give at least one command") if steps.empty?

    AgentRun.transaction do
      @project.save!
      AgentRun.create!(user_id: current_user_id, project: @project, kind: "prepare", prompt: "Prepare the project", steps:)
    end
    render json: Preparation.state(@project), status: :created
  end

  private
    def set_project
      @project = current_projects.find(params[:project_id])
    end
end
