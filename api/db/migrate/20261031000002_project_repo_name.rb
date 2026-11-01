class ProjectRepoName < ActiveRecord::Migration[8.1]
  def up
    return if column_exists?(:projects, :repo_name)

    execute <<~'SQL'
      -- Repository name taken from repo_url; also the project's folder name under the
      -- service user's home, so it is unique across all projects.
      ALTER TABLE projects ADD COLUMN repo_name text;

      UPDATE projects p
      SET repo_name = CASE WHEN n.rn = 1 THEN n.base ELSE n.base || '-' || p.id END
      FROM (
          SELECT id,
                 regexp_replace(regexp_replace(repo_url, '(\.git)?/*$', ''), '^.*[/:]', '') AS base,
                 row_number() OVER (
                     PARTITION BY regexp_replace(regexp_replace(repo_url, '(\.git)?/*$', ''), '^.*[/:]', '')
                     ORDER BY id
                 ) AS rn
          FROM projects
      ) n
      WHERE n.id = p.id;

      -- Existing clones live in the old <projects_dir>/<id> folders; re-clone them.
      UPDATE projects
      SET status = 'failed', error = 'project folder moved; retry the clone', updated_at = now()
      WHERE status <> 'failed';

      ALTER TABLE projects ALTER COLUMN repo_name SET NOT NULL;
      CREATE UNIQUE INDEX projects_repo_name_idx ON projects (repo_name);
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
