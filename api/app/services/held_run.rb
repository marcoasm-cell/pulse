# A run Pulse held (status `held`): its changes are a commit on the branch
# pulse/run-<id> of the project's clone, never pushed as they are, since they
# may contain a secret or a changed CI workflow. Someone approves them, which
# puts them on `dev`, or discards them.
module HeldRun
  class Error < StandardError; end

  module_function

  def branch(run) = "pulse/run-#{run.id}"

  # Keeps `sha` until someone decides.
  def keep(run, sha)
    Git.set_branch(run.project.dir, branch(run), sha)
  end

  # Pushes the held changes to `dev`, on top of whatever got there since; the
  # run is then reviewed. Raises Error (or Git::Error, e.g. on conflicts)
  # leaving it held.
  def approve(run)
    decide(run) do
      project = run.project
      raise Error, "project is #{project.status}; its repository isn't cloned" unless project.ready?

      config = Pulse.settings
      committer = Git::Identity.new(name: config.git_author_name, email: config.git_author_email)
      sha = Git.land(project.dir, run.commit_sha, Project::WORK_BRANCH, project.git_auth, committer:)
      run.update!(status: "reviewed", commit_sha: sha)
    end
  end

  # Drops the held changes; the run is then rejected, without a commit.
  def discard(run)
    decide(run) { run.update!(status: "rejected", commit_sha: nil) }
  end

  # `run` (a finished follow-up) has the held changes of its parent in its own:
  # there's nothing left to decide about them.
  def continued!(parent, run)
    return unless AgentRun.held.where(id: parent.id)
      .update_all(status: "reviewed", commit_sha: nil, error: "its changes were continued in run ##{run.id}") == 1

    drop_branch(parent)
  end

  def drop_branch(run)
    Git.delete_branch(run.project.dir, branch(run))
  rescue Git::Error => e
    Rails.logger.warn("could not delete #{branch(run)}: project_id=#{run.project_id} error=#{e.message}")
  end

  # One decision at a time, and none while a follow-up is working on them.
  def decide(run)
    run.with_lock do
      raise Error, "run is already #{run.status}" unless run.held?
      if (child = AgentRun.running.find_by(parent_run_id: run.id))
        raise Error, "run ##{child.id} is continuing it; wait for it to finish or cancel it"
      end

      yield
    end
    drop_branch(run)
    run.task&.run_reviewed!(run)
    run
  end
end
