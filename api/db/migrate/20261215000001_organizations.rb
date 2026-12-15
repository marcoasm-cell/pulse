# Organizations: everything (projects and, through them, runs, tasks, live apps;
# git hosts, tracker connections and chats) belongs to one. Users can be members
# of several, as admins or members; `users.admin` becomes the role in the
# organization existing data is moved to, and `users.superadmin` (the server's
# admins: the only ones running terminals and live apps without the sandbox).
class Organizations < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE organizations (
          id         bigserial   PRIMARY KEY,
          name       text        NOT NULL CHECK (length(btrim(name)) > 0),
          created_at timestamptz NOT NULL DEFAULT now(),
          updated_at timestamptz NOT NULL DEFAULT now()
      );

      CREATE TABLE organization_members (
          organization_id bigint      NOT NULL REFERENCES organizations (id) ON DELETE CASCADE,
          user_id         bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
          role            text        NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
          created_at      timestamptz NOT NULL DEFAULT now(),
          updated_at      timestamptz NOT NULL DEFAULT now(),
          PRIMARY KEY (organization_id, user_id)
      );

      CREATE INDEX organization_members_user_idx ON organization_members (user_id);

      ALTER TABLE projects ADD COLUMN organization_id bigint REFERENCES organizations (id) ON DELETE CASCADE;
      ALTER TABLE git_hosts ADD COLUMN organization_id bigint REFERENCES organizations (id) ON DELETE CASCADE;
      ALTER TABLE integrations ADD COLUMN organization_id bigint REFERENCES organizations (id) ON DELETE CASCADE;
      ALTER TABLE chats ADD COLUMN organization_id bigint REFERENCES organizations (id) ON DELETE CASCADE;
    SQL

    # Existing data goes to one organization, with every user in it.
    execute <<~'SQL'
      DO $$
      DECLARE org bigint;
      BEGIN
          IF EXISTS (SELECT 1 FROM users) THEN
              INSERT INTO organizations (name) VALUES ('Default') RETURNING id INTO org;
              INSERT INTO organization_members (organization_id, user_id, role)
                  SELECT org, id, CASE WHEN admin THEN 'admin' ELSE 'member' END FROM users;
              UPDATE projects SET organization_id = org;
              UPDATE git_hosts SET organization_id = org;
              UPDATE integrations SET organization_id = org;
              UPDATE chats SET organization_id = org;
          END IF;
      END $$;
    SQL

    execute <<~'SQL'
      ALTER TABLE projects ALTER COLUMN organization_id SET NOT NULL;
      ALTER TABLE git_hosts ALTER COLUMN organization_id SET NOT NULL;
      ALTER TABLE integrations ALTER COLUMN organization_id SET NOT NULL;
      ALTER TABLE chats ALTER COLUMN organization_id SET NOT NULL;

      CREATE INDEX projects_organization_idx ON projects (organization_id);
      CREATE INDEX chats_organization_idx ON chats (organization_id, user_id);

      -- Names are unique per user and organization; hosts are looked up the same way.
      DROP INDEX git_hosts_user_name_key;
      DROP INDEX git_hosts_user_host_idx;
      CREATE UNIQUE INDEX git_hosts_org_user_name_key ON git_hosts (organization_id, user_id, lower(name));
      CREATE INDEX git_hosts_org_user_host_idx ON git_hosts (organization_id, user_id, host);

      -- One connection per tracker, user and organization.
      ALTER TABLE integrations DROP CONSTRAINT integrations_user_id_source_key;
      ALTER TABLE integrations ADD CONSTRAINT integrations_org_user_source_key UNIQUE (organization_id, user_id, source);

      -- Admins are per organization now; the server-wide flag stays for what
      -- isn't about an organization (terminals and live apps without the sandbox).
      ALTER TABLE users RENAME COLUMN admin TO superadmin;
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
