class Init < ActiveRecord::Migration[8.1]
  def up
    # Databases created by the earlier Rust version of pulse are kept as they are.
    return if table_exists?(:users)

    execute <<~'SQL'
      CREATE TABLE users (
          id            bigserial   PRIMARY KEY,
          email         text        NOT NULL UNIQUE,
          name          text        NOT NULL,
          password_hash text        NOT NULL,
          created_at    timestamptz NOT NULL DEFAULT now(),
          updated_at    timestamptz NOT NULL DEFAULT now()
      );

      CREATE TABLE user_settings (
          user_id             bigint      PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
          provider            text        NOT NULL DEFAULT 'claude_code' CHECK (provider IN ('claude_code', 'gemini')),
          model               text,
          -- Provider API/OAuth token, AES-256-GCM encrypted (nonce || ciphertext || tag).
          token_encrypted     bytea,
          -- HTTPS git credentials used for clone/pull/push; SSH URLs use the service's keys.
          git_username        text,
          git_token_encrypted bytea,
          updated_at          timestamptz NOT NULL DEFAULT now()
      );

      CREATE TABLE projects (
          id          bigserial   PRIMARY KEY,
          user_id     bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          name        text        NOT NULL,
          repo_url    text        NOT NULL,
          -- Branch tasks run on: 'dev' when the repo has one, otherwise 'main'.
          branch      text,
          status      text        NOT NULL DEFAULT 'cloning' CHECK (status IN ('cloning', 'ready', 'failed')),
          error       text,
          created_at  timestamptz NOT NULL DEFAULT now(),
          updated_at  timestamptz NOT NULL DEFAULT now()
      );

      CREATE INDEX projects_user_idx ON projects (user_id);

      CREATE TABLE tasks (
          id             bigserial   PRIMARY KEY,
          user_id        bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          project_id     bigint      NOT NULL REFERENCES projects (id) ON DELETE CASCADE,
          -- Earlier task whose prompt/result is added as context to this one.
          parent_task_id bigint      REFERENCES tasks (id) ON DELETE SET NULL,
          status         text        NOT NULL DEFAULT 'queued'
                                     CHECK (status IN ('queued', 'running', 'completed', 'failed', 'cancelled')),
          prompt         text        NOT NULL,
          result         text,
          error          text,
          process_id     integer,
          provider       text        NOT NULL CHECK (provider IN ('claude_code', 'gemini')),
          model          text,
          commit_sha     text,
          created_at     timestamptz NOT NULL DEFAULT now(),
          started_at     timestamptz,
          finished_at    timestamptz
      );

      CREATE INDEX tasks_user_idx ON tasks (user_id, created_at DESC);
      CREATE INDEX tasks_queue_idx ON tasks (project_id, created_at) WHERE status = 'queued';
      -- Enforces at most one running task per project.
      CREATE UNIQUE INDEX tasks_one_running_per_project ON tasks (project_id) WHERE status = 'running';
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
