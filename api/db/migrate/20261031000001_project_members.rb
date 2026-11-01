class ProjectMembers < ActiveRecord::Migration[8.1]
  def up
    return if table_exists?(:project_members)

    execute <<~'SQL'
      CREATE TABLE project_members (
          project_id bigint      NOT NULL REFERENCES projects (id) ON DELETE CASCADE,
          user_id    bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          permission text        NOT NULL CHECK (permission IN ('reader', 'developer', 'maintainer')),
          created_at timestamptz NOT NULL DEFAULT now(),
          updated_at timestamptz NOT NULL DEFAULT now(),
          PRIMARY KEY (project_id, user_id)
      );

      CREATE INDEX project_members_user_idx ON project_members (user_id);
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
