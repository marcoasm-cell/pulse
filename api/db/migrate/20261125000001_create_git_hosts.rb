class CreateGitHosts < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      -- A user's HTTPS credentials for a git host. A repository uses the ones
      -- whose host matches its URL, so a token is never sent to another host.
      -- A user can connect any number of hosts, one connection per host.
      CREATE TABLE git_hosts (
          id              bigserial   PRIMARY KEY,
          user_id         bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          source          text        NOT NULL CHECK (source IN ('github', 'gitlab', 'gitea')),
          -- Self-hosted instance URL; NULL is github.com / gitlab.com.
          base_url        text,
          -- `host[:port]` of the instance (lowercase): the repositories it's used for.
          host            text        NOT NULL,
          -- Access token with push access, AES-256-GCM encrypted (nonce || ciphertext || tag).
          token_encrypted bytea       NOT NULL,
          -- Who the token belongs to, as reported by the host when it was saved.
          account         text,
          created_at      timestamptz NOT NULL DEFAULT now(),
          updated_at      timestamptz NOT NULL DEFAULT now(),
          UNIQUE (user_id, host)
      );

      -- The single git token in the settings was sent to every repository's host.
      -- Keep it for the host it must have been for: when all the user's HTTPS
      -- projects (owned or assigned) are on github.com, or all on gitlab.com.
      WITH hosts AS (
          SELECT DISTINCT u.user_id, lower(substring(p.repo_url FROM '^https://(?:[^/@]*@)?([^/:]+)')) AS host
          FROM projects p
          JOIN (SELECT id AS project_id, user_id FROM projects
                UNION SELECT project_id, user_id FROM project_members) u ON u.project_id = p.id
          WHERE p.repo_url LIKE 'https://%'
      ), single AS (
          SELECT user_id, min(host) AS host FROM hosts GROUP BY user_id HAVING count(*) = 1
      )
      INSERT INTO git_hosts (user_id, source, host, token_encrypted)
      SELECT s.user_id, CASE single.host WHEN 'github.com' THEN 'github' ELSE 'gitlab' END, single.host, s.git_token_encrypted
      FROM user_settings s
      JOIN single USING (user_id)
      WHERE s.git_token_encrypted IS NOT NULL AND single.host IN ('github.com', 'gitlab.com');

      ALTER TABLE user_settings DROP COLUMN git_username, DROP COLUMN git_token_encrypted;
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
