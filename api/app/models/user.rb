class User < ApplicationRecord
  MIN_PASSWORD_LENGTH = 6

  has_one :settings, class_name: "UserSettings"
  has_many :projects
  has_many :agent_runs
  has_many :integrations
  has_many :git_hosts
  has_many :project_memberships, class_name: "ProjectMember"
  has_many :organization_memberships, class_name: "OrganizationMember"
  has_many :organizations, through: :organization_memberships

  # Whether they're an admin of `organization`.
  def admin_of?(organization)
    organization.present? && organization_memberships.exists?(organization_id: organization.id, role: "admin")
  end

  # Owners and the organization's admins rename, re-clone and delete projects.
  def manages?(project)
    project.user_id == id || admin_of?(project.organization)
  end

  # Creates the user together with their default settings, as a member (or
  # admin) of `organization`; without one, in an organization of their own,
  # named `organization_name` (their name by default), as its admin. The first
  # user is also the server's admin (`superadmin`): the only kind that runs
  # terminals and live apps without the sandbox.
  def self.register!(email:, name:, password:, organization: nil, admin: false, organization_name: nil)
    transaction do
      user = create!(email:, name:, superadmin: !exists?, password_hash: hash_password(password)).tap(&:create_settings!)
      if organization
        organization.memberships.create!(user:, role: admin ? "admin" : "member")
      else
        Organization.create_for!(user, name: organization_name.presence || name)
      end
      user
    end
  end

  # The organization they work in when none is chosen: the first they joined.
  def default_organization
    organization_memberships.order(:created_at, :organization_id).first&.organization
  end

  def self.hash_password(password)
    Argon2::Password.create(password)
  end

  def password_matches?(password)
    Argon2::Password.verify_password(password.to_s, password_hash)
  rescue Argon2::ArgonHashFail
    false
  end

  def password=(password)
    self.password_hash = self.class.hash_password(password)
  end

  def serializable_hash(options = nil)
    super({ except: :password_hash }.merge(options || {}))
  end
end
