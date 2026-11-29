# A web terminal on a project is recorded as a run of kind `terminal`: it holds
# the project's one run slot while it's open, so no agent run or command
# changes the clone under it (and it doesn't change theirs).
class TerminalRuns < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_kind_check;
      ALTER TABLE agent_runs ADD CONSTRAINT agent_runs_kind_check CHECK (kind IN ('agent', 'command', 'terminal'));
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
