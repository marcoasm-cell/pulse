# Projects pick the git host whose credentials they use, instead of taking the
# one of whoever is acting on them that matches the repository's host. A user
# can now connect several tokens for the same host (e.g. two github.com
# accounts) and choose one per project.
class ProjectsGitHost < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE git_hosts DROP CONSTRAINT git_hosts_user_id_host_key;
      CREATE INDEX git_hosts_user_host_idx ON git_hosts (user_id, host);

      -- The git host whose token clones, pulls and pushes the repository: one of
      -- the owner's, on the repository's host. NULL for SSH URLs (the server's
      -- keys) and public repositories. Disconnecting it is refused while
      -- projects use it (see GitHostsController#destroy).
      ALTER TABLE projects ADD COLUMN git_host_id bigint REFERENCES git_hosts (id) ON DELETE SET NULL;
      CREATE INDEX projects_git_host_idx ON projects (git_host_id);

      -- Until now an HTTPS repository used the owner's connection for its host
      -- (one per host): link it to that one.
      UPDATE projects p SET git_host_id = h.id
      FROM git_hosts h
      WHERE h.user_id = p.user_id
        AND p.repo_url LIKE 'https://%'
        AND h.host = lower(substring(p.repo_url FROM '^https://(?:[^/@]*@)?([^/]+)'));
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
