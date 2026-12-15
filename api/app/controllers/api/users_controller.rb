# The current organization's users: only its admins see and manage them.
class Api::UsersController < Api::BaseController
  before_action :admin!

  def index
    members = current_organization.memberships.includes(:user).sort_by { it.user.name.downcase }
    render json: members.map { member_json(it.user, it) }
  end

  def show
    member = membership
    render json: member_json(member.user, member)
  end

  # POST {email, name?, password?, admin?}: adds a user to the organization.
  # An existing account (by email) is just added; otherwise it's created,
  # with name and password.
  def create
    email = email_param
    admin = boolean(params[:admin])
    if (user = User.find_by(email:))
      conflict!("#{email} is already in this organization") if current_organization.member?(user)

      member = current_organization.memberships.create!(user:, role: admin ? "admin" : "member")
      return render json: member_json(user, member), status: :created
    end

    name = name_param
    password = params.require(:password).to_s
    password_length!(password)
    user = begin
      User.register!(email:, name:, password:, organization: current_organization, admin:)
    rescue ActiveRecord::RecordNotUnique
      conflict!("email already registered")
    end
    render json: member_json(user), status: :created
  end

  # PATCH {email?, name?, password?, admin?}: admin is the role in this
  # organization. The account itself (email, name, password) only changes when
  # the user is in no organization the current user isn't an admin of.
  def update
    member = membership
    user = member.user
    if %i[email name password].any? { params.key?(it) } && !manages_account?(user)
      forbidden!("#{user.name} is also in organizations you don't manage; only their role can change here")
    end

    user.email = email_param if params.key?(:email)
    user.name = name_param if params.key?(:name)
    if (password = params[:password].to_s).present?
      password_length!(password)
      user.password = password
    end
    if params.key?(:admin)
      admin = boolean(params[:admin])
      bad_request!("you can't remove your own admin rights") if user.id == current_user_id && !admin
      member.role = admin ? "admin" : "member"
    end
    begin
      ActiveRecord::Base.transaction do
        user.save!
        member.save!
      end
    rescue ActiveRecord::RecordNotUnique
      conflict!("email already registered")
    end
    render json: member_json(user, member)
  end

  # Removes the user from the organization (and its projects); the account,
  # and what they own in it, are kept.
  def destroy
    member = membership
    bad_request!("you can't remove yourself from the organization") if member.user_id == current_user_id

    ActiveRecord::Base.transaction do
      ProjectMember.where(user_id: member.user_id, project_id: current_organization.projects.select(:id)).delete_all
      member.delete
    end
    head :no_content
  end

  private
    def membership
      current_organization.memberships.includes(:user).find_by!(user_id: params[:id])
    end

    # Whether every organization the user is in is one the current user is an admin of.
    def manages_account?(user)
      managed = current_user.organization_memberships.admin.select(:organization_id)
      !user.organization_memberships.where.not(organization_id: managed).exists?
    end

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
