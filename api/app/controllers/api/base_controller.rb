# All `/api` routes except auth need `Authorization: Bearer <token>`. The token
# also says which of the user's organizations they're working in (see
# #current_organization); everything they see and do is in that one.
class Api::BaseController < ApplicationController
  JWT_ALGORITHM = "HS256".freeze

  before_action :authenticate!, except: :not_found

  def self.issue_token(user_id, organization_id = nil)
    settings = Pulse.settings
    payload = { sub: user_id, org: organization_id, exp: settings.jwt_ttl_hours.hours.from_now.to_i }.compact
    JWT.encode(payload, settings.jwt_secret, JWT_ALGORITHM)
  end

  private
    attr_reader :current_user_id

    def authenticate!
      token = request.authorization.to_s.delete_prefix("Bearer ")
      unauthorized! if token.empty? || token == request.authorization
      payload, = JWT.decode(token, Pulse.settings.jwt_secret, true, algorithm: JWT_ALGORITHM, leeway: 60)
      @current_user_id = Integer(payload.fetch("sub"))
      @token_organization_id = payload["org"] && Integer(payload["org"])
    rescue JWT::DecodeError, KeyError, ArgumentError, TypeError
      unauthorized!
    end

    def current_user
      @current_user ||= User.find(current_user_id)
    end

    # The organization the user works in: the token's, while they're still a
    # member of it, otherwise the first they joined. nil when they're in none.
    def current_organization_or_nil
      return @current_organization if defined?(@current_organization)

      @current_organization =
        (@token_organization_id && current_user.organizations.find_by(id: @token_organization_id)) ||
        current_user.default_organization
    end

    def current_organization
      current_organization_or_nil or forbidden!("you aren't a member of any organization")
    end

    def admin?
      current_user.admin_of?(current_organization_or_nil)
    end

    # Only the current organization's admins.
    def admin!
      forbidden!("only admins can do this") unless admin?
    end

    # Projects the current user can see in the current organization: all of
    # them for its admins, otherwise the ones they own or are assigned to.
    def current_projects
      Project.visible_to(current_user, current_organization)
    end

    # Runs of the projects the current user can see.
    def current_runs
      AgentRun.where(project_id: current_projects.select(:id))
    end

    # The current user's git hosts and tracker connections in the current organization.
    def current_git_hosts
      current_user.git_hosts.where(organization: current_organization)
    end

    def current_integrations
      current_user.integrations.where(organization: current_organization)
    end

    # The user, their role in `organization` (`admin`) and, when `organization`
    # is the one they work in, it and the others they can switch to.
    def me_json(user, organization)
      memberships = user.organization_memberships.includes(:organization).order(:created_at, :organization_id)
      current = memberships.find { it.organization_id == organization&.id }
      user.as_json.merge(
        admin: current&.admin? || false,
        organization: current&.organization_json,
        organizations: memberships.map(&:organization_json)
      )
    end

    # A user as seen in the current organization: with whether they're one of its admins.
    def member_json(user, membership = nil)
      membership ||= user.organization_memberships.find_by(organization_id: current_organization.id)
      user.as_json.merge(admin: membership&.admin? || false)
    end

    # A token for `organization` (the user's default one without it), with the
    # user as seen in it.
    def auth_response(user, organization = user.default_organization)
      { token: self.class.issue_token(user.id, organization&.id), user: me_json(user, organization) }
    end

    # The `images` param (of runs and chat messages) as [content_type, bytes]
    # pairs: [{content_type, data}], data base64 (or a data: URL).
    def image_params
      images = params[:images]
      return [] if images.blank?

      bad_request!("images must be a list") unless images.is_a?(Array)
      bad_request!("at most #{AgentRunImage::MAX_COUNT} images") if images.size > AgentRunImage::MAX_COUNT
      images.map do |image|
        bad_request!("each image needs content_type and data") unless image.is_a?(ActionController::Parameters)
        data = image[:data].to_s
        content_type = image[:content_type].to_s.presence
        # A data: URL carries its own content type.
        if (url = data.match(/\Adata:([^;,]+);base64,/))
          content_type ||= url[1]
          data = url.post_match
        end
        bad_request!("images must be one of: #{AgentRunImage::TYPES.keys.join(", ")}") unless AgentRunImage::TYPES.key?(content_type)
        bytes = begin
          Base64.strict_decode64(data.delete("\r\n"))
        rescue ArgumentError
          bad_request!("image data must be base64")
        end
        bad_request!("image is empty") if bytes.empty?
        bad_request!("images can be at most #{AgentRunImage::MAX_BYTES / 1024 / 1024} MB") if bytes.bytesize > AgentRunImage::MAX_BYTES
        [ content_type, bytes ]
      end
    end
end
