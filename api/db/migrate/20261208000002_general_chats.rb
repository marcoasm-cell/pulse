# General chats: conversations with the agent that aren't about a project (no
# project_id). The agent then works in an empty folder of the user's own.
class GeneralChats < ActiveRecord::Migration[8.1]
  def up
    execute "ALTER TABLE chats ALTER COLUMN project_id DROP NOT NULL"
  end

  def down
    execute <<~'SQL'
      DELETE FROM chats WHERE project_id IS NULL;
      ALTER TABLE chats ALTER COLUMN project_id SET NOT NULL;
    SQL
  end
end
