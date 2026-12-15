class Api::AuthController < Api::BaseController
  skip_before_action :authenticate!

  # POST {email, name, password, organization?}: the user starts in an
  # organization of their own, named `organization` (their name without it),
  # as its admin; admins of other organizations can add them to theirs.
  def register
    bad_request!("registration is disabled") unless Pulse.settings.allow_registration
    email = params.require(:email).to_s.strip.downcase
    name = params.require(:name).to_s.strip
    password = params.require(:password).to_s
    organization_name = string_param(:organization)
    bad_request!("invalid email") unless email.include?("@")
    bad_request!("password must be at least #{User::MIN_PASSWORD_LENGTH} characters") if password.length < User::MIN_PASSWORD_LENGTH
    bad_request!("name is required") if name.empty?
    if organization_name && organization_name.length > Organization::MAX_NAME_LENGTH
      bad_request!("organization can be at most #{Organization::MAX_NAME_LENGTH} characters")
    end
    conflict!("email already registered") if User.exists?(email:)

    user = begin
      User.register!(email:, name:, password:, organization_name:)
    rescue ActiveRecord::RecordNotUnique
      conflict!("email already registered")
    end
    render json: auth_response(user), status: :created
  end

  def login
    user = User.find_by(email: params.require(:email).to_s.strip.downcase)
    unauthorized! unless user&.password_matches?(params.require(:password))
    render json: auth_response(user)
  end
end
