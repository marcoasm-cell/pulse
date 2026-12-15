# The current user's git host credentials in the current organization
# (`/api/me/git_hosts`): any number, several for the same host too. Each
# project uses the one it's linked to, so which token is used depends on the
# organization the project is in.
class Api::GitHostsController < Api::BaseController
  def index
    render json: current_git_hosts.order(Arel.sql("lower(name)"), :id)
  end

  # POST {source, name?, base_url?, token}: connects a host. base_url is the
  # instance for self-hosted ones (github.com / gitlab.com without it). name is
  # what it's shown as (unique per user); the token's account without one.
  def create
    source = params[:source]
    bad_request!("source must be one of: #{GitHosts::SOURCES.join(", ")}") unless GitHosts::SOURCES.include?(source)

    save(current_git_hosts.new(source:, organization: current_organization), status: :created)
  end

  # PATCH {name?, base_url?, token?}: changes a connection; an empty token keeps the saved one.
  def update
    save(current_git_hosts.find(params[:id]), status: :ok)
  end

  # 409 while projects use it: they'd lose access to their repository.
  def destroy
    git_host = current_git_hosts.find(params[:id])
    if (names = git_host.projects.order(:name).pluck(:name)).any?
      conflict!("used by #{names.join(", ")}; link #{names.one? ? "it" : "them"} to another git host first")
    end

    git_host.destroy!
    head :no_content
  end

  private
    # Applies the params and checks the token against the host before saving.
    def save(git_host, status:)
      git_host.base_url = string_param(:base_url).presence&.delete_suffix("/") if params.key?(:base_url)
      git_host.name = string_param(:name) if params.key?(:name)
      if (token = string_param(:token).presence)
        git_host.token = token
      end
      bad_request!("token is required") unless git_host.token_encrypted
      # The name may only be known once the account is (below).
      git_host.validate
      git_host.errors.delete(:name, :blank) if git_host.new_record? && !params.key?(:name)
      bad_request!(git_host.errors.full_messages.to_sentence) if git_host.errors.any?

      # A host of another kind can answer without saying who the token is for
      # (e.g. gitlab.com connected as GitHub): refuse it rather than save no account.
      # Its commit identity is refreshed with it: what the projects' commits are authored by.
      begin
        owner = git_host.client.owner
        git_host.account = owner.account.presence or
          raise Trackers::Error, "it didn't say who the token belongs to; check it's a #{git_host.source} server"
        git_host.author_name = owner.name
        git_host.author_email = owner.email
      rescue Trackers::Error => e
        bad_request!("could not connect to #{git_host.host}: #{e.message}")
      end
      git_host.name = git_host.account if git_host.name.blank?
      bad_request!(git_host.errors.full_messages.to_sentence) unless git_host.valid?
      begin
        git_host.save!
      rescue ActiveRecord::RecordNotUnique
        bad_request!("Name has already been taken")
      end
      render json: git_host, status:
    end
end
