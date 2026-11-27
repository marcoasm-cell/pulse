# All `/api` routes except auth need `Authorization: Bearer <token>`.
class Api::BaseController < ApplicationController
  JWT_ALGORITHM = "HS256".freeze

  before_action :authenticate!, except: :not_found

  def self.issue_token(user_id)
    settings = Pulse.settings
    JWT.encode({ sub: user_id, exp: settings.jwt_ttl_hours.hours.from_now.to_i }, settings.jwt_secret, JWT_ALGORITHM)
  end

  private
    attr_reader :current_user_id

    def authenticate!
      token = request.authorization.to_s.delete_prefix("Bearer ")
      unauthorized! if token.empty? || token == request.authorization
      payload, = JWT.decode(token, Pulse.settings.jwt_secret, true, algorithm: JWT_ALGORITHM, leeway: 60)
      @current_user_id = Integer(payload.fetch("sub"))
    rescue JWT::DecodeError, KeyError, ArgumentError, TypeError
      unauthorized!
    end

    def current_user
      @current_user ||= User.find(current_user_id)
    end

    def admin!
      forbidden!("only admins can do this") unless current_user.admin?
    end

    # Projects the current user can see: all of them for admins, otherwise the
    # ones they own or are assigned to.
    def current_projects
      Project.visible_to(current_user)
    end

    # Runs of the projects the current user can see.
    def current_runs
      AgentRun.where(project_id: current_projects.select(:id))
    end

    def auth_response(user)
      { token: self.class.issue_token(user.id), user: }
    end
end
