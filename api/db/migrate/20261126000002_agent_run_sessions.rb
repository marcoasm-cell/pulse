# The provider's conversation id for a run, so a follow-up run can resume the
# same conversation instead of only getting the previous outcome as text.
class AgentRunSessions < ActiveRecord::Migration[8.1]
  def up
    execute "ALTER TABLE agent_runs ADD COLUMN IF NOT EXISTS session_id text"
  end

  def down
    execute "ALTER TABLE agent_runs DROP COLUMN IF EXISTS session_id"
  end
end
