class TaskReviewAndAdmins < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      -- Finished tasks are reviewed (accepted) or rejected by a person.
      ALTER TABLE tasks DROP CONSTRAINT tasks_status_check;
      ALTER TABLE tasks ADD CONSTRAINT tasks_status_check
          CHECK (status IN ('queued', 'running', 'completed', 'failed', 'cancelled', 'reviewed', 'rejected'));

      -- Admins manage users; the oldest existing user becomes one.
      ALTER TABLE users ADD COLUMN IF NOT EXISTS admin boolean NOT NULL DEFAULT false;
      UPDATE users SET admin = true WHERE id = (SELECT min(id) FROM users)
          AND NOT EXISTS (SELECT 1 FROM users WHERE admin);
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
