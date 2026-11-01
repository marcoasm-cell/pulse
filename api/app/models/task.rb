class Task < ApplicationRecord
  enum :status, %w[queued running completed failed cancelled reviewed rejected].index_by(&:itself)

  # Statuses a finished task can be reviewed from.
  REVIEWABLE = %w[completed failed].freeze

  belongs_to :user
  belongs_to :project
  # Earlier task whose prompt and outcome are added as context to this one.
  belongs_to :parent_task, class_name: "Task", optional: true

  # Atomically moves up to `limit` queued tasks to `running`: the oldest queued
  # task of each ready project that has nothing running. The partial unique index
  # `tasks_one_running_per_project` guarantees one running task per project.
  # Bypasses the query cache, which would replay an earlier claim.
  def self.claim_next(limit)
    uncached { find_by_sql([ <<~SQL, limit ]) }
      UPDATE tasks SET status = 'running', started_at = now()
      WHERE id IN (
          SELECT DISTINCT ON (t.project_id) t.id
          FROM tasks t
          JOIN projects p ON p.id = t.project_id AND p.status = 'ready'
          WHERE t.status = 'queued'
            AND NOT EXISTS (SELECT 1 FROM tasks r WHERE r.project_id = t.project_id AND r.status = 'running')
          ORDER BY t.project_id, t.created_at
          LIMIT ?
      )
      RETURNING *
    SQL
  end

  # Marks tasks left `running` by a previous process (crash/restart) as failed.
  def self.fail_orphaned
    running.update_all(
      status: "failed", error: "interrupted: pulse restarted while the task was running",
      process_id: nil, finished_at: Time.current
    )
  end

  def finish!(status, result: nil, error: nil, commit_sha: nil)
    update!(status:, result:, error:, commit_sha:, process_id: nil, finished_at: Time.current)
  end
end
