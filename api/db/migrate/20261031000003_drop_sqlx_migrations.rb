# Bookkeeping of the earlier Rust version's migrations; schema_migrations replaces it.
class DropSqlxMigrations < ActiveRecord::Migration[8.1]
  def up
    drop_table :_sqlx_migrations, if_exists: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
