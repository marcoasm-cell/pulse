# Preparing a project (see Preparation): installing its languages and
# dependencies in its sandbox home and trying its tests, as a run of kind
# `prepare` whose `steps` say how each went.
class ProjectPreparation < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_kind_check;
      ALTER TABLE agent_runs ADD CONSTRAINT agent_runs_kind_check CHECK (kind IN
          ('agent', 'command', 'terminal', 'promote', 'prepare'));
      ALTER TABLE agent_runs ADD COLUMN steps jsonb NOT NULL DEFAULT '[]';
      ALTER TABLE projects ADD COLUMN languages_command text;
      ALTER TABLE projects ADD COLUMN dependencies_command text;
      -- What was installed last (see Preparation.fingerprint); null until it was.
      ALTER TABLE projects ADD COLUMN setup_fingerprint text;
    SQL
  end

  def down
    execute <<~'SQL'
      DELETE FROM agent_runs WHERE kind = 'prepare';
      ALTER TABLE agent_runs DROP CONSTRAINT agent_runs_kind_check;
      ALTER TABLE agent_runs ADD CONSTRAINT agent_runs_kind_check CHECK (kind IN
          ('agent', 'command', 'terminal', 'promote'));
      ALTER TABLE agent_runs DROP COLUMN steps;
      ALTER TABLE projects DROP COLUMN languages_command;
      ALTER TABLE projects DROP COLUMN dependencies_command;
      ALTER TABLE projects DROP COLUMN setup_fingerprint;
    SQL
  end
end
