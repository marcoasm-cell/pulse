# Chats: conversations with the agent about a project, outside of runs. The
# agent reads the project's clone (read-only) and answers; nothing is committed.
# Each chat belongs to the user who started it and is kept until they delete it.
class CreateChats < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE chats (
          id         bigserial   PRIMARY KEY,
          user_id    bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          project_id bigint      NOT NULL REFERENCES projects (id) ON DELETE CASCADE,
          title      text        NOT NULL CHECK (length(btrim(title)) > 0),
          provider   text        NOT NULL CHECK (provider IN ('claude_code', 'gemini')),
          model      text,
          -- The provider conversation the next reply resumes (Claude Code only).
          session_id text,
          created_at timestamptz NOT NULL DEFAULT now(),
          updated_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE INDEX chats_user_idx ON chats (user_id, updated_at DESC);
      CREATE INDEX chats_project_idx ON chats (project_id);

      CREATE TABLE chat_messages (
          id          bigserial   PRIMARY KEY,
          chat_id     bigint      NOT NULL REFERENCES chats (id) ON DELETE CASCADE,
          role        text        NOT NULL CHECK (role IN ('user', 'assistant')),
          content     text        NOT NULL DEFAULT '',
          -- An assistant message is `pending` while the agent writes it.
          status      text        NOT NULL DEFAULT 'completed'
                                  CHECK (status IN ('pending', 'completed', 'failed', 'cancelled')),
          error       text,
          created_at  timestamptz NOT NULL DEFAULT now(),
          finished_at timestamptz
      );
      CREATE INDEX chat_messages_chat_idx ON chat_messages (chat_id, id);
      -- One reply at a time per chat.
      CREATE UNIQUE INDEX chat_messages_one_pending ON chat_messages (chat_id) WHERE status = 'pending';
    SQL
  end

  def down
    execute <<~'SQL'
      DROP TABLE chat_messages;
      DROP TABLE chats;
    SQL
  end
end
