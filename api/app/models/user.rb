class User < ApplicationRecord
  MIN_PASSWORD_LENGTH = 8

  has_one :settings, class_name: "UserSettings"
  has_many :projects
  has_many :agent_runs
  has_many :integrations
  has_many :git_hosts
  has_many :project_memberships, class_name: "ProjectMember"

  # The credentials for a repository: those of the connected git host it's on.
  def git_auth_for(url)
    GitHosts.auth_for(self, url)
  end

  # Owners and admins rename, re-clone and delete projects.
  def manages?(project)
    admin? || project.user_id == id
  end

  # Creates the user together with their default settings. The first user is an admin.
  def self.register!(email:, name:, password:, admin: !exists?)
    transaction do
      create!(email:, name:, admin:, password_hash: hash_password(password)).tap(&:create_settings!)
    end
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
