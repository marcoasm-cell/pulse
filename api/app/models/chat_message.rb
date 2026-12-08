# One message of a Chat: the user's, or the agent's reply (`pending` while it
# is being written).
class ChatMessage < ApplicationRecord
  enum :role, %w[user assistant].index_by(&:itself)
  enum :status, %w[pending completed failed cancelled].index_by(&:itself)

  belongs_to :chat

  # Marks replies left `pending` by a previous process (crash/restart) as failed.
  def self.fail_orphaned
    pending.update_all(status: "failed", error: "interrupted: pulse restarted while the agent was replying",
      finished_at: Time.current)
  end

  def finish!(status, content: "", error: nil)
    update!(status:, content:, error:, finished_at: Time.current)
  end

  def as_json(*)
    { id:, chat_id:, role:, content:, status:, error:, created_at:, finished_at: }
  end
end
