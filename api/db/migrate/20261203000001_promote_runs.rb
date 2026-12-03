# Promoting a branch (dev → staging, staging or dev → main) is queued as a run
# of kind `promote`: it takes the project's run slot like any other run, so it
# never touches the clone while an agent, command or terminal uses it.
class PromoteRuns < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_kind_check;
      ALTER TABLE agent_runs
          ADD CONSTRAINT agent_runs_kind_check CHECK (kind IN ('agent', 'command', 'terminal', 'promote')),
          -- What a promote run merges (source_branch) into what (target_branch).
          ADD COLUMN source_branch text,
          ADD COLUMN target_branch text,
          ADD CONSTRAINT agent_runs_promote_fields_check
              CHECK ((kind = 'promote') = (source_branch IS NOT NULL) AND (kind = 'promote') = (target_branch IS NOT NULL));
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
