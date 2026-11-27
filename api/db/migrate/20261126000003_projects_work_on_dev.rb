# Agent runs always work on `dev` now; projects cloned on `main` before that
# get `dev` created from `main` by their next run.
class ProjectsWorkOnDev < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE projects SET branch = 'dev' WHERE branch IS NOT NULL AND branch <> 'dev'"
  end

  def down
  end
end
