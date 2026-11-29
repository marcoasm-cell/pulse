# Projects get predefined commands (tests, lint, build...) that anyone on the
# project can run: they're queued and run like agent runs (one at a time per
# project, in the sandbox), as runs of kind `command`, without a provider.
class CommandRuns < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      -- [{"name": "test", "command": "bin/rails test"}, ...], set by the owner or an admin.
      ALTER TABLE projects ADD COLUMN commands jsonb NOT NULL DEFAULT '[]';

      ALTER TABLE agent_runs
          ADD COLUMN kind text NOT NULL DEFAULT 'agent' CHECK (kind IN ('agent', 'command')),
          -- Which of the project's commands; the command line itself is in `prompt`,
          -- as it was when the run was queued.
          ADD COLUMN command_name text,
          ALTER COLUMN provider DROP NOT NULL,
          ADD CONSTRAINT agent_runs_kind_fields_check
              CHECK ((kind = 'agent') = (provider IS NOT NULL) AND (kind = 'command') = (command_name IS NOT NULL));
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
