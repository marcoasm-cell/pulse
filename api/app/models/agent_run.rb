class AgentRun < ApplicationRecord
  enum :status, %w[queued running completed held failed cancelled reviewed rejected].index_by(&:itself)
  # An agent run sends `prompt` to a provider's CLI and commits what it changed;
  # a command run runs one of the project's commands (`command_name`, its
  # command line in `prompt`) and keeps nothing; a terminal run is a web
  # terminal session (see TerminalSession), which keeps nothing either; a
  # promote run merges `source_branch` into `target_branch` on the remote (see
  # Git.promote); a prepare run installs what the project needs, in `steps`
  # (see Preparation).
  enum :kind, %w[agent command terminal promote prepare].index_by(&:itself)

  # Statuses a finished run can be reviewed from. A `held` run's changes aren't
  # on `dev` yet, for the reasons in `held_reasons`: reviewing it puts them
  # there and rejecting it drops them (see HeldRun).
  REVIEWABLE = %w[completed held failed].freeze

  belongs_to :user
  belongs_to :project
  # Earlier run whose prompt and outcome are added as context to this one.
  belongs_to :parent_run, class_name: "AgentRun", optional: true
  # The Pulse task it works on; its status follows the run (see Task).
  belongs_to :task, optional: true
  # The chat message that shows it, when it was started from a chat (see Chat#run!).
  has_one :chat_message
  has_one :chat, through: :chat_message
  # Attached to the prompt, `image_count` of them; deleted with the run (ON DELETE CASCADE).
  has_many :images, -> { order(:position) }, class_name: "AgentRunImage"

  # Atomically moves up to `limit` queued runs to `running`: the oldest queued
  # run of each ready project that has nothing running. The partial unique index
  # `agent_runs_one_running_per_project` guarantees at most one run in progress per project.
  # Bypasses the query cache, which would replay an earlier claim.
  def self.claim_next(limit)
    uncached { find_by_sql([ <<~SQL, limit ]) }
      UPDATE agent_runs SET status = 'running', started_at = now()
      WHERE id IN (
          SELECT DISTINCT ON (t.project_id) t.id
          FROM agent_runs t
          JOIN projects p ON p.id = t.project_id AND p.status = 'ready'
          WHERE t.status = 'queued'
            AND NOT EXISTS (SELECT 1 FROM agent_runs r WHERE r.project_id = t.project_id AND r.status = 'running')
          ORDER BY t.project_id, t.created_at
          LIMIT ?
      )
      RETURNING *
    SQL
  end

  # Marks runs left `running` by a previous process (crash/restart) as failed.
  def self.fail_orphaned
    running.update_all(
      status: "failed", error: "interrupted: pulse restarted while the run was in progress",
      process_id: nil, finished_at: Time.current
    )
  end

  def finish!(status, result: nil, error: nil, commit_sha: nil, held_reasons: [])
    transaction do
      update!(status:, result:, error:, commit_sha:, held_reasons:, process_id: nil, finished_at: Time.current)
      chat_message&.run_finished!(self)
    end
    task&.run_finished!(self)
  end
end
