# The current user's git host credentials (`/api/me/git_hosts`), any number of
# hosts, one connection per host.
class Api::GitHostsController < Api::BaseController
  def index
    render json: current_user.git_hosts.order(:host)
  end

  # POST {source, base_url?, token}: connects a host. base_url is the instance
  # for self-hosted ones (github.com / gitlab.com without it); 409 if that host
  # is already connected.
  def create
    source = params[:source]
    bad_request!("source must be one of: #{GitHosts::SOURCES.join(", ")}") unless GitHosts::SOURCES.include?(source)

    save(current_user.git_hosts.new(source:), status: :created)
  end

  # PATCH {base_url?, token?}: changes a connection; an empty token keeps the saved one.
  def update
    save(current_user.git_hosts.find(params[:id]), status: :ok)
  end

  def destroy
    current_user.git_hosts.find(params[:id]).destroy!
    head :no_content
  end

  private
    # Applies the params and checks the token against the host before saving.
    def save(git_host, status:)
      git_host.base_url = string_param(:base_url).presence&.delete_suffix("/") if params.key?(:base_url)
      if (token = string_param(:token).presence)
        git_host.token = token
      end
      bad_request!("token is required") unless git_host.token_encrypted
      unless git_host.valid?
        conflict!("#{git_host.host} is already connected") if git_host.errors.of_kind?(:host, :taken)
        bad_request!(git_host.errors.full_messages.to_sentence)
      end

      begin
        git_host.account = git_host.client.account
      rescue Trackers::Error => e
        bad_request!("could not connect to #{git_host.host}: #{e.message}")
      end
      begin
        git_host.save!
      rescue ActiveRecord::RecordNotUnique
        conflict!("#{git_host.host} is already connected")
      end
      render json: git_host, status:
    end
end
