# One message of a Chat: the user's, or the agent's reply (`pending` while it
# is being written). A run started from the chat is an agent's message too, with
# its `agent_run`: its state is the run's, and its content the run's output once
# it finishes.
class ChatMessage < ApplicationRecord
  enum :role, %w[user assistant].index_by(&:itself)
  enum :status, %w[pending completed failed cancelled].index_by(&:itself)

  belongs_to :chat
  belongs_to :agent_run, optional: true
  # Attached to a user's message (see ChatMessageImage).
  has_many :images, -> { order(:position) }, class_name: "ChatMessageImage"

  scope :of_active_runs, -> { where(agent_run_id: AgentRun.where(status: %w[queued running]).select(:id)) }

  # Marks replies left `pending` by a previous process (crash/restart) as failed.
  def self.fail_orphaned
    pending.update_all(status: "failed", error: "interrupted: pulse restarted while the agent was replying",
      finished_at: Time.current)
  end

  def finish!(status, content: "", error: nil)
    # Written even when it's the same as this copy's: the reply so far was
    # saved in the meantime (see ChatResponder#stream).
    content_will_change!
    update!(status:, content:, error:, finished_at: Time.current)
  end

  # The run it shows is over: keeps its output, and the chat goes on from the
  # run's conversation. Not when it failed or was cancelled: what it did was
  # reverted, so the chat goes on from where it was (see ChatResponder.run_note).
  def run_finished!(run)
    ok = run.completed? || run.held?
    finish!(ok ? "completed" : run.status, content: run.result.to_s.strip, error: run.error)
    chat.session_id = run.session_id if ok && run.session_id
    chat.updated_at = Time.current
    chat.save!
  end

  def as_json(*)
    { id:, chat_id:, role:, content:, status:, error:, image_count:, created_at:, finished_at:, run: agent_run&.as_json }
  end
end
