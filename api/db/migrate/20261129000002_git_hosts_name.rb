# Git hosts get a name the user picks (e.g. "Work GitLab"), which is how
# they're told apart when a project picks one: several can be on the same host.
class GitHostsName < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE git_hosts ADD COLUMN name text;

      -- Existing ones are named after their account, or their host when it was
      -- never looked up; repeats get their id.
      UPDATE git_hosts h SET name = n.name || CASE WHEN n.nth > 1 THEN ' #' || h.id ELSE '' END
      FROM (
          SELECT id, coalesce(account, host) AS name,
                 row_number() OVER (PARTITION BY user_id, lower(coalesce(account, host)) ORDER BY id) AS nth
          FROM git_hosts
      ) n
      WHERE n.id = h.id;

      ALTER TABLE git_hosts ALTER COLUMN name SET NOT NULL;
      CREATE UNIQUE INDEX git_hosts_user_name_key ON git_hosts (user_id, lower(name));
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
