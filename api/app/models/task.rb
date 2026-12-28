# A work item in a project, tracked in Pulse itself. Agent runs started from it
# move it along (see #run_created!, #run_finished!, #run_reviewed!); people can
# also set its status by hand.
class Task < ApplicationRecord
  STATUSES = %w[todo in_progress in_review done].freeze
  enum :status, STATUSES.index_by(&:itself)

  belongs_to :project
  belongs_to :assignee, class_name: "User", optional: true
  belongs_to :creator, class_name: "User", optional: true
  has_many :agent_runs

  normalizes :title, with: ->(t) { t.strip }
  normalizes :description, with: ->(d) { d.to_s.strip }

  validates :title, presence: true, length: { maximum: 300 }
  validate :assignee_sees_project, if: -> { assignee && project }

  # Board order: by status, then most recently updated first.
  scope :board_order, -> { in_order_of(:status, STATUSES).order(updated_at: :desc) }

  # The automatic moves only advance a task that is where the run left it, so a
  # status someone set by hand is kept.

  # A run was queued for it: work has started.
  def run_created!
    update!(status: "in_progress") if todo?
  end

  # Its run finished: completed (and held) runs are ready for review.
  def run_finished!(run)
    update!(status: "in_review") if (run.completed? || run.held?) && in_progress?
  end

  # Its run was reviewed (done) or rejected (back to do).
  def run_reviewed!(run)
    if run.reviewed? && !done?
      update!(status: "done")
    elsif run.rejected? && in_review?
      update!(status: "todo")
    end
  end

  def as_json(*)
    {
      id:, project_id:, title:, description:, status:, assignee_id:, creator_id:,
      assignee: assignee&.slice(:id, :name, :email),
      created_at:, updated_at:
    }
  end

  private
    def assignee_sees_project
      errors.add(:assignee, "can't see this project") unless project.visible_to?(assignee)
    end
end
