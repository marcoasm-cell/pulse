class Project < ApplicationRecord
  # Agents always run on `dev`. Repos without one get it created from `main`
  # (and pushed) when cloned.
  WORK_BRANCH = "dev".freeze
  BASE_BRANCH = "main".freeze
  STAGING_BRANCH = "staging".freeze
  # What each branch can be promoted from (see Git.promote), the
  # first being the default: dev goes to staging, staging (or dev) to main.
  PROMOTIONS = {
    STAGING_BRANCH => [ WORK_BRANCH ],
    BASE_BRANCH => [ STAGING_BRANCH, WORK_BRANCH ]
  }.freeze

  # The project's commands (tests, lint, build...): what anyone on the project
  # can run, in the sandbox, without writing a command line themselves.
  MAX_COMMANDS = 20
  COMMAND_NAME = /\A[A-Za-z0-9][A-Za-z0-9 _.:-]{0,39}\z/
  MAX_COMMAND_LENGTH = 2000

  # How long the live app's setup and start command lines can be.
  MAX_LIVE_COMMAND_LENGTH = 2000

  # What Pulse runs on an agent's changes before pushing them (see AgentRunner).
  MAX_VERIFY_COMMAND_LENGTH = 2000

  enum :status, %w[cloning ready failed].index_by(&:itself)

  belongs_to :organization
  belongs_to :user
  # Whose token clones, pulls and pushes the repository (see #git_auth).
  belongs_to :git_host, optional: true
  has_many :agent_runs
  has_many :tasks
  has_many :members, class_name: "ProjectMember"
  # The project's `dev` running on the server (see LiveApps).
  has_one :live_app

  # The tracker project the tasks come from: both set, or neither.
  validates :task_tracker, inclusion: { in: Trackers::SOURCES }, allow_nil: true
  validate :task_tracker_link
  validate :git_host_matches_repository, if: :git_host
  validate :commands_are_valid
  validate :databases_are_valid
  validates :live_setup, :live_start, length: { maximum: MAX_LIVE_COMMAND_LENGTH }
  validates :verify_command, :languages_command, :dependencies_command, length: { maximum: MAX_VERIFY_COMMAND_LENGTH }

  # Without one, the owner's first organization.
  before_validation(on: :create) { self.organization ||= user&.default_organization }

  # The organization's projects `user` sees: all of them for its admins; for
  # its other members the ones they own or are assigned to; none for others.
  def self.visible_to(user, organization)
    return none unless organization

    projects = where(organization_id: organization.id)
    membership = user.organization_memberships.find_by(organization_id: organization.id) or return none
    return projects if membership.admin?

    projects.where(user_id: user.id).or(projects.where(id: ProjectMember.where(user_id: user.id).select(:project_id)))
  end

  def visible_to?(user)
    Project.visible_to(user, organization).exists?(id:)
  end

  # The repository name from its URL, e.g. `git@github.com:org/api.git` → `api`.
  # nil when it isn't usable as a folder name.
  def self.repo_name(url)
    name = url.sub(%r{/+\z}, "").delete_suffix(".git").split(%r{[/:]}, -1).last
    name if name.present? && !name.start_with?(".") && name.match?(/\A[A-Za-z0-9_.-]+\z/)
  end

  def self.repo_name_taken?(repo_name)
    exists?(repo_name:) || Pulse.settings.projects_dir.join(repo_name).exist?
  end

  # The project's working copy, `<projects_dir>/<repo_name>`.
  def dir
    Pulse.settings.projects_dir.join(repo_name)
  end

  # The command line of the command named `name`, or nil.
  def command_line(name)
    commands.find { |c| c["name"] == name }&.fetch("command")
  end

  # Normalizes [{name, command}] as given by the API: stripped, in order.
  def commands=(list)
    super(Array(list).map do |c|
      c = c.respond_to?(:to_unsafe_h) ? c.to_unsafe_h : c.to_h
      { "name" => c["name"].to_s.strip, "command" => c["command"].to_s.strip }
    end)
  end

  # The temporary databases its sandboxes start (see SandboxDatabases), in
  # order: the first one is DATABASE_URL. Blanks and repeats are dropped.
  def databases=(list)
    super(Array(list).map { |d| d.to_s.strip }.compact_blank.uniq)
  end

  def languages_command=(line)
    super(line.to_s.strip.presence)
  end

  def dependencies_command=(line)
    super(line.to_s.strip.presence)
  end

  def verify_command=(line)
    super(line.to_s.strip.presence)
  end

  def live_setup=(line)
    super(line.to_s.strip.presence)
  end

  def live_start=(line)
    super(line.to_s.strip.presence)
  end

  # Whether it says how to start its live app.
  def live? = live_start.present?

  # The credentials for every git command on the repository: those of its git
  # host, whoever runs it. None without one (SSH URLs use the server's keys).
  def git_auth
    git_host&.git_auth || Git::NO_AUTH
  end

  # Who its runs' commits are authored by: the owner of its git host's token;
  # nil (the configured [git] identity) without one.
  def commit_author
    git_host&.commit_author
  end

  private
    def commands_are_valid
      errors.add(:commands, "can't be more than #{MAX_COMMANDS}") if commands.size > MAX_COMMANDS
      names = commands.map { |c| c["name"] }
      commands.each do |c|
        unless c["name"].match?(COMMAND_NAME)
          errors.add(:commands, "name #{c["name"].inspect} must be 1-40 letters, digits, spaces or _.:-")
        end
        if c["command"].empty? || c["command"].length > MAX_COMMAND_LENGTH
          errors.add(:commands, "#{c["name"].inspect} needs a command line of at most #{MAX_COMMAND_LENGTH} characters")
        end
      end
      dups = names.select { |n| names.count { |m| m.casecmp?(n) } > 1 }.uniq
      errors.add(:commands, "names must be unique: #{dups.join(", ")}") if dups.any?
    end

    def databases_are_valid
      unknown = databases - SandboxDatabases::ENGINES
      errors.add(:databases, "can only be #{SandboxDatabases::ENGINES.join(" or ")}, not #{unknown.join(", ")}") if unknown.any?
    end

    def git_host_matches_repository
      if git_host.user_id != user_id || git_host.organization_id != organization_id
        errors.add(:git_host, "must be one of the project owner's in its organization")
      elsif GitHosts.origin(repo_url) != git_host.origin
        errors.add(:git_host, "is for #{git_host.host}, not this repository's host")
      end
    end

    def task_tracker_link
      if task_tracker && task_tracker_id.blank?
        errors.add(:base, "task_tracker_id is required with task_tracker")
      elsif !task_tracker && task_tracker_id
        errors.add(:base, "task_tracker_id needs a task_tracker")
      end
    end
end
