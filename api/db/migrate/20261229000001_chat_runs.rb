# Runs started from a chat: they continue its conversation, and the chat shows
# them (and goes on from them) as the agent's message `agent_run_id`.
class ChatRuns < ActiveRecord::Migration[8.1]
  def change
    add_column :chat_messages, :agent_run_id, :bigint
    add_foreign_key :chat_messages, :agent_runs, on_delete: :nullify, name: "chat_messages_agent_run_id_fkey"
    add_index :chat_messages, :agent_run_id, unique: true, where: "agent_run_id IS NOT NULL", name: "chat_messages_agent_run_key"
    # The run's provider session has a private chat in it: only its user resumes it.
    add_column :agent_runs, :private_session, :boolean, null: false, default: false
  end
end
