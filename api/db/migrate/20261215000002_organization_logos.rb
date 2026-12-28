# An organization's logo, set by its admins. Kept in its own table so loading
# organizations (every /api/me) doesn't load the image; `organizations.logo_updated_at`
# says whether there's one and changes with it, so clients know to reload it.
class OrganizationLogos < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      CREATE TABLE organization_logos (
          organization_id bigint      PRIMARY KEY REFERENCES organizations (id) ON DELETE CASCADE,
          content_type    text        NOT NULL
                                      CHECK (content_type IN ('image/png', 'image/jpeg', 'image/gif', 'image/webp')),
          data            bytea       NOT NULL,
          created_at      timestamptz NOT NULL DEFAULT now(),
          updated_at      timestamptz NOT NULL DEFAULT now()
      );
      ALTER TABLE organizations ADD COLUMN logo_updated_at timestamptz;
    SQL
  end

  def down
    execute <<~'SQL'
      ALTER TABLE organizations DROP COLUMN logo_updated_at;
      DROP TABLE organization_logos;
    SQL
  end
end
