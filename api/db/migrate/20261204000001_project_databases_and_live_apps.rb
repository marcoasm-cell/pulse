# Projects get temporary databases (PostgreSQL, MySQL) started in the sandbox
# of every run, terminal and live app (see SandboxDatabases), and a live app:
# the project's `dev` running on the server, behind <slug>.<[live] domain> (see
# LiveApps and Pulse::LiveProxy).
class ProjectDatabasesAndLiveApps < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE projects
          -- Which temporary databases its sandboxes start, in this order: the first is DATABASE_URL.
          ADD COLUMN databases text[] NOT NULL DEFAULT '{}'
              CHECK (databases <@ ARRAY['postgres', 'mysql']::text[]),
          -- How its live app starts: `live_setup` (optional) then `live_start`, which must
          -- listen on $PORT. No live app without live_start.
          ADD COLUMN live_setup text,
          ADD COLUMN live_start text;

      -- A project's live app, one at most: kept once started so its slug (and URL)
      -- stays the same; `status` says whether it's running.
      CREATE TABLE live_apps (
          id bigserial PRIMARY KEY,
          project_id bigint NOT NULL UNIQUE REFERENCES projects (id) ON DELETE CASCADE,
          -- Who started it last.
          user_id bigint REFERENCES users (id) ON DELETE SET NULL,
          -- Its host is <slug>.<[live] domain>.
          slug text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'),
          status text NOT NULL DEFAULT 'stopped' CHECK (status IN ('starting', 'running', 'stopped', 'failed')),
          -- Where it listens (127.0.0.1) while starting or running.
          port integer,
          -- The dev commit it runs.
          commit_sha text,
          error text,
          -- The end of its output, saved when it stops.
          log text,
          started_at timestamptz,
          stopped_at timestamptz,
          created_at timestamptz NOT NULL DEFAULT now(),
          updated_at timestamptz NOT NULL DEFAULT now()
      );
    SQL
  end

  def down
    drop_table :live_apps
    remove_column :projects, :databases
    remove_column :projects, :live_setup
    remove_column :projects, :live_start
  end
end
