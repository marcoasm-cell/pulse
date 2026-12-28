# Getting a project ready for agents: its languages and dependencies installed
# in its sandbox home and clone, where they're kept, and its tests passing. The
# steps are command lines ProjectInspector proposes and the user can change,
# run as a run of kind `prepare` (see AgentRunner). Tests that pass become the
# project's check command.
module Preparation
  STEPS = %w[languages dependencies tests].freeze

  module_function

  # The commands to show, whether they were proposed or saved, and how the last
  # preparation went.
  def state(project)
    run = last_run(project)
    proposal = inspect(project)
    commands = if run
      step = run.steps.find { |s| s["name"] == "tests" }
      { languages_command: project.languages_command, dependencies_command: project.dependencies_command,
        test_command: step ? step["command"] : project.verify_command, databases: project.databases }
    else
      { languages_command: project.languages_command || proposal&.languages_command,
        dependencies_command: project.dependencies_command || proposal&.dependencies_command,
        test_command: project.verify_command || proposal&.test_command,
        databases: project.databases | proposal&.databases.to_a }
    end
    { **commands, proposal: proposal&.to_h, prepared: project.setup_fingerprint.present?, run: }
  end

  def last_run(project)
    project.agent_runs.prepare.order(id: :desc).first
  end

  # nil when the repository isn't there to read.
  def inspect(project)
    return unless project.ready? && (sha = Git.resolve(project.dir, "refs/remotes/origin/#{Project::WORK_BRANCH}"))

    ProjectInspector.new(project.dir, sha).proposal
  end

  def steps(project, test_command)
    STEPS.zip([ project.languages_command, project.dependencies_command, test_command ]).filter_map do |name, command|
      { "name" => name, "command" => command, "status" => "queued" } if command.present?
    end
  end

  # Installs the project's languages, then its dependencies; nil without any.
  def install_command(project)
    [ project.languages_command, project.dependencies_command ].compact.map { |c| "{ #{c}\n}" }.join(" && ").presence
  end

  # Changes when what has to be installed for `sha` does: the commands, or the
  # version files and lockfiles.
  def fingerprint(project, sha)
    files = Git.files(project.dir, sha).select { |path, _| ProjectInspector::DEPENDENCY_FILES.include?(File.basename(path)) }
    Digest::SHA256.hexdigest([ project.languages_command, project.dependencies_command, files.sort ].to_json)
  end
end
