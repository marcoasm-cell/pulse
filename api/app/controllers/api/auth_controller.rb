class Api::AuthController < Api::BaseController
  skip_before_action :authenticate!

  def register
    bad_request!("registration is disabled") unless Pulse.settings.allow_registration
    email = params.require(:email).to_s.strip.downcase
    name = params.require(:name).to_s.strip
    password = params.require(:password).to_s
    bad_request!("invalid email") unless email.include?("@")
    bad_request!("password must be at least #{User::MIN_PASSWORD_LENGTH} characters") if password.length < User::MIN_PASSWORD_LENGTH
    bad_request!("name is required") if name.empty?
    conflict!("email already registered") if User.exists?(email:)

    user = begin
      User.register!(email:, name:, password:)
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
