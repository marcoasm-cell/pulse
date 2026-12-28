# Whether anyone with the address can use the project's live app, without
# going through Pulse (see LiveApps).
class PublicLiveApps < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :live_public, :boolean, null: false, default: false
  end
end
