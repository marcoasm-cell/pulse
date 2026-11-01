# Only admins see and manage users.
class Api::UsersController < Api::BaseController
  before_action :admin!

  def index
    render json: User.order(:name)
  end

  def show
    render json: User.find(params[:id])
  end

  # POST {email, name, password, admin?}
  def create
    email, name = email_param, name_param
    password = params.require(:password).to_s
    password_length!(password)
    user = begin
      User.register!(email:, name:, password:, admin: boolean(params[:admin]))
    rescue ActiveRecord::RecordNotUnique
      conflict!("email already registered")
    end
    render json: user, status: :created
  end

  # PATCH {email?, name?, password?, admin?}
  def update
    user = User.find(params[:id])
    user.email = email_param if params.key?(:email)
    user.name = name_param if params.key?(:name)
    if (password = params[:password].to_s).present?
      password_length!(password)
      user.password = password
    end
    if params.key?(:admin)
      admin = boolean(params[:admin])
      bad_request!("you can't remove your own admin rights") if user.id == current_user_id && !admin
      user.admin = admin
    end
    begin
      user.save!
    rescue ActiveRecord::RecordNotUnique
      conflict!("email already registered")
    end
    render json: user
  end

  private
    def email_param
      params.require(:email).to_s.strip.downcase.tap { |email| bad_request!("invalid email") unless email.include?("@") }
    end

    def name_param
      params.require(:name).to_s.strip.presence or bad_request!("name is required")
    end

    def password_length!(password)
      bad_request!("password must be at least #{User::MIN_PASSWORD_LENGTH} characters") if password.length < User::MIN_PASSWORD_LENGTH
    end
end
