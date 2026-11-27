class ProjectTaskTracker < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      -- The tracker project (Jira project, Trello board, GitHub repository...) the
      -- project's tasks come from: the tracker and the project's id in it.
      ALTER TABLE projects
          ADD COLUMN task_tracker    text CHECK (task_tracker IN ('jira', 'trello', 'openproject', 'github', 'gitlab', 'linear')),
          ADD COLUMN task_tracker_id text,
          ADD CONSTRAINT projects_task_tracker_link_check CHECK ((task_tracker IS NULL) = (task_tracker_id IS NULL));
    SQL
  end

  def down
    execute "ALTER TABLE projects DROP COLUMN task_tracker, DROP COLUMN task_tracker_id"
  end
end
