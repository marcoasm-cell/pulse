class Project < ApplicationRecord
  # Agents always run on `dev`. Repos without one get it created from `main`
  # (and pushed) when cloned.
  WORK_BRANCH = "dev".freeze
  BASE_BRANCH = "main".freeze

  enum :status, %w[cloning ready failed].index_by(&:itself)

  belongs_to :user
  has_many :agent_runs
  has_many :tasks
  has_many :members, class_name: "ProjectMember"

  # The tracker project the tasks come from: both set, or neither.
  validates :task_tracker, inclusion: { in: Trackers::SOURCES }, allow_nil: true
  validate :task_tracker_link

  # Admins see every project; everyone else the ones they own or are assigned to.
  def self.visible_to(user)
    return all if user.admin?

    where(user_id: user.id).or(where(id: ProjectMember.where(user_id: user.id).select(:project_id)))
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

  private
    def task_tracker_link
      if task_tracker && task_tracker_id.blank?
        errors.add(:base, "task_tracker_id is required with task_tracker")
      elsif !task_tracker && task_tracker_id
        errors.add(:base, "task_tracker_id needs a task_tracker")
      end
    end
end
