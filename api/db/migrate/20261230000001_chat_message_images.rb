# Images attached to a chat message (pasted or picked in the chat), as for
# runs (see AgentRunImages): written where the agent can read them when it
# replies (see ChatResponder) and kept with the message.
# `chat_messages.image_count` saves showing a chat from counting them.
class ChatMessageImages < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE chat_message_images (
          id              bigserial   PRIMARY KEY,
          chat_message_id bigint      NOT NULL REFERENCES chat_messages (id) ON DELETE CASCADE,
          position        integer     NOT NULL CHECK (position >= 0),
          content_type    text        NOT NULL
                                      CHECK (content_type IN ('image/png', 'image/jpeg', 'image/gif', 'image/webp')),
          data            bytea       NOT NULL,
          created_at      timestamptz NOT NULL DEFAULT now(),
          UNIQUE (chat_message_id, position)
      );
      ALTER TABLE chat_messages ADD COLUMN image_count integer NOT NULL DEFAULT 0;
    SQL
  end

  def down
    execute <<~'SQL'
      ALTER TABLE chat_messages DROP COLUMN image_count;
      DROP TABLE chat_message_images;
    SQL
  end
end
