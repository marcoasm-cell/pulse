# Images attached to an agent run's prompt (pasted or picked in the run form).
# They're written where the agent can read them when the run starts (see
# AgentRunner) and kept with the run. `agent_runs.image_count` saves listing
# runs from counting them.
class AgentRunImages < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE agent_run_images (
          id           bigserial   PRIMARY KEY,
          agent_run_id bigint      NOT NULL REFERENCES agent_runs (id) ON DELETE CASCADE,
          position     integer     NOT NULL CHECK (position >= 0),
          content_type text        NOT NULL
                                   CHECK (content_type IN ('image/png', 'image/jpeg', 'image/gif', 'image/webp')),
          data         bytea       NOT NULL,
          created_at   timestamptz NOT NULL DEFAULT now(),
          UNIQUE (agent_run_id, position)
      );
      ALTER TABLE agent_runs ADD COLUMN image_count integer NOT NULL DEFAULT 0;
    SQL
  end

  def down
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP COLUMN image_count;
      DROP TABLE agent_run_images;
    SQL
  end
end
