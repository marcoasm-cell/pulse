# Held runs: an agent run whose changes Pulse didn't push to `dev` because they
# need someone's OK first (see RunGuard and HeldRun); `held_reasons` says why.
# `projects.verify_command` is what Pulse runs on an agent's changes before
# pushing them.
class HeldRuns < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_status_check;
      ALTER TABLE agent_runs ADD CONSTRAINT agent_runs_status_check CHECK (status IN
          ('queued', 'running', 'completed', 'held', 'failed', 'cancelled', 'reviewed', 'rejected'));
      ALTER TABLE agent_runs ADD COLUMN held_reasons text[] NOT NULL DEFAULT '{}';
      ALTER TABLE projects ADD COLUMN verify_command text;
    SQL
  end

  def down
    execute <<~'SQL'
      UPDATE agent_runs SET status = 'failed', error = 'held: ' || array_to_string(held_reasons, '; ') WHERE status = 'held';
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_status_check;
      ALTER TABLE agent_runs ADD CONSTRAINT agent_runs_status_check CHECK (status IN
          ('queued', 'running', 'completed', 'failed', 'cancelled', 'reviewed', 'rejected'));
      ALTER TABLE agent_runs DROP COLUMN held_reasons;
      ALTER TABLE projects DROP COLUMN verify_command;
    SQL
  end
end
