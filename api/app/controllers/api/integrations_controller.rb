# The current user's connections to task trackers in the current organization
# (`/api/me/integrations`): each organization has its own, with its own token.
class Api::IntegrationsController < Api::BaseController
  def index
    render json: current_integrations.order(:source)
  end

  # PUT {base_url?, username?, token?}: connects or updates a tracker. The token
  # is required the first time; the credentials are checked before saving.
  def update
    source = params[:source]
    bad_request!("source must be one of: #{Trackers::SOURCES.join(", ")}") unless Trackers::SOURCES.include?(source)

    integration = current_integrations.find_or_initialize_by(source:)
    integration.base_url = string_param(:base_url).presence&.delete_suffix("/") if params.key?(:base_url)
    integration.username = string_param(:username).presence if params.key?(:username)
    if (token = string_param(:token).presence)
      integration.token = token
    end
    bad_request!("token is required") unless integration.token_encrypted
    bad_request!(integration.errors.full_messages.to_sentence) unless integration.valid?

    begin
      integration.account = integration.client.account
    rescue Trackers::Error => e
      bad_request!("could not connect to #{source}: #{e.message}")
    end
    created = integration.new_record?
    integration.save!
    render json: integration, status: created ? :created : :ok
  end

  # GET → [{id, name}]: the tracker's projects, loaded live, to link pulse
  # projects to (see Project#task_tracker).
  def projects
    integration = current_integrations.find_by!(source: params[:source])
    render json: integration.client.projects
  rescue Trackers::Error => e
    bad_request!("could not load #{integration.source} projects: #{e.message}")
  end

  def destroy
    current_integrations.find_by!(source: params[:source]).destroy!
    head :no_content
  end
end
