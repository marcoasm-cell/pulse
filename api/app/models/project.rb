class Project < ApplicationRecord
  # Tasks run on `dev`; repos without one fall back to `main`.
  BRANCH_PREFERENCE = %w[dev main].freeze

  enum :status, %w[cloning ready failed].index_by(&:itself)

  belongs_to :user
  has_many :tasks
  has_many :members, class_name: "ProjectMember"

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
end
