# Tasks are now the work items loaded from trackers (Jira, Trello...); what pulse
# runs against a repository is an agent run.
class RenameTasksToAgentRuns < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE tasks RENAME TO agent_runs;
      ALTER SEQUENCE tasks_id_seq RENAME TO agent_runs_id_seq;
      ALTER TABLE agent_runs RENAME COLUMN parent_task_id TO parent_run_id;

      ALTER INDEX tasks_pkey RENAME TO agent_runs_pkey;
      ALTER INDEX tasks_user_idx RENAME TO agent_runs_user_idx;
      ALTER INDEX tasks_queue_idx RENAME TO agent_runs_queue_idx;
      ALTER INDEX tasks_one_running_per_project RENAME TO agent_runs_one_running_per_project;

      ALTER TABLE agent_runs RENAME CONSTRAINT tasks_status_check TO agent_runs_status_check;
      ALTER TABLE agent_runs RENAME CONSTRAINT tasks_provider_check TO agent_runs_provider_check;
      ALTER TABLE agent_runs RENAME CONSTRAINT tasks_user_id_fkey TO agent_runs_user_id_fkey;
      ALTER TABLE agent_runs RENAME CONSTRAINT tasks_project_id_fkey TO agent_runs_project_id_fkey;
      ALTER TABLE agent_runs RENAME CONSTRAINT tasks_parent_task_id_fkey TO agent_runs_parent_run_id_fkey;
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
