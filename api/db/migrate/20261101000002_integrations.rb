class Integrations < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      -- A user's connection to a task tracker, used to load the tasks assigned to them.
      CREATE TABLE integrations (
          id              bigserial   PRIMARY KEY,
          user_id         bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          source          text        NOT NULL
                                      CHECK (source IN ('jira', 'trello', 'openproject', 'github', 'gitlab', 'linear')),
          -- Site or self-hosted instance URL; NULL uses the service's public API.
          base_url        text,
          -- Jira: account email; Trello: API key. Unused by the others.
          username        text,
          -- API token, AES-256-GCM encrypted (nonce || ciphertext || tag).
          token_encrypted bytea       NOT NULL,
          -- Who the token belongs to, as reported by the service when it was saved.
          account         text,
          created_at      timestamptz NOT NULL DEFAULT now(),
          updated_at      timestamptz NOT NULL DEFAULT now(),
          UNIQUE (user_id, source)
      );
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
