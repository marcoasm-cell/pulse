# The models each user suggests in the model pickers, per provider, as
# `{ "claude_code": [{ "id", "name" }], ... }`: edited in the settings instead
# of listed by the provider's API. A provider without a key uses the default
# list (see ProviderModels).
class UserSettingsModels < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE user_settings ADD COLUMN models jsonb NOT NULL DEFAULT '{}';
    SQL
  end

  def down
    execute <<~'SQL'
      ALTER TABLE user_settings DROP COLUMN models;
    SQL
  end
end
