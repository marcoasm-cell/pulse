# Pulse's own task tracking: work items in a project, which agent runs can be
# started from (agent_runs.task_id). Tracker tasks (Jira, Linear...) are still
# loaded live and not stored.
class CreateTasks < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE tasks (
          id          bigserial   PRIMARY KEY,
          project_id  bigint      NOT NULL REFERENCES projects (id) ON DELETE CASCADE,
          title       text        NOT NULL CHECK (length(btrim(title)) > 0),
          -- Markdown.
          description text        NOT NULL DEFAULT '',
          status      text        NOT NULL DEFAULT 'todo'
                                  CHECK (status IN ('todo', 'in_progress', 'in_review', 'done')),
          assignee_id bigint      REFERENCES users (id) ON DELETE SET NULL,
          creator_id  bigint      REFERENCES users (id) ON DELETE SET NULL,
          created_at  timestamptz NOT NULL DEFAULT now(),
          updated_at  timestamptz NOT NULL DEFAULT now()
      );
      CREATE INDEX tasks_project_idx ON tasks (project_id, status);
      CREATE INDEX tasks_assignee_idx ON tasks (assignee_id) WHERE status <> 'done';

      -- The task a run works on; runs are kept when their task is deleted.
      ALTER TABLE agent_runs ADD COLUMN task_id bigint REFERENCES tasks (id) ON DELETE SET NULL;
      CREATE INDEX agent_runs_task_idx ON agent_runs (task_id) WHERE task_id IS NOT NULL;
    SQL
  end

  def down
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP COLUMN task_id;
      DROP TABLE tasks;
    SQL
  end
end
