# Promotes a branch: dev → staging, staging (or dev) → main. Queued as a run of
# kind `promote` that the dispatcher runs like any other (one at a time per
# project; see Git.promote). Anyone who sees the project promotes to staging;
# only the owner or an admin to main.
class Api::ProjectPromotionsController < Api::BaseController
  # POST {to: "staging" | "main", from?} → 201 with the queued run. `from`
  # defaults to dev for staging and to staging for main.
  def create
    project = current_projects.find(params[:project_id])
    to = params.require(:to).to_s
    sources = Project::PROMOTIONS[to] or
      bad_request!("to must be one of: #{Project::PROMOTIONS.keys.join(", ")}")
    from = params[:from].presence&.to_s || sources.first
    bad_request!("#{to} can be promoted from #{sources.join(" or ")}, not #{from}") unless sources.include?(from)
    if to == Project::BASE_BRANCH && !current_user.manages?(project)
      forbidden!("only the owner or an admin can promote to #{to}")
    end
    conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?

    run = AgentRun.create!(user_id: current_user_id, project:, kind: "promote", source_branch: from, target_branch: to,
      prompt: "Promote #{from} to #{to}")
    render json: run, status: :created
  end
end
