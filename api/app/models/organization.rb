# What everything in Pulse belongs to: its members, projects (and through them
# runs, tasks and live apps), and each member's git hosts, tracker connections
# and chats in it. A user can be a member of several and works in one at a
# time (see Api::BaseController#current_organization), so the tokens used are
# that organization's.
class Organization < ApplicationRecord
  MAX_NAME_LENGTH = 100

  has_many :memberships, class_name: "OrganizationMember", dependent: :delete_all
  has_many :users, through: :memberships
  has_many :projects
  has_many :git_hosts
  has_many :integrations
  has_many :chats
  has_one :logo, class_name: "OrganizationLogo", dependent: :delete

  normalizes :name, with: ->(n) { n.to_s.strip }

  validates :name, presence: true, length: { maximum: MAX_NAME_LENGTH }

  # Creates it with `user` as its admin.
  def self.create_for!(user, name:)
    transaction do
      create!(name:).tap { |org| org.memberships.create!(user:, role: "admin") }
    end
  end

  # Sets (`content_type`, `bytes`) or, with nil, removes the logo.
  def update_logo!(content_type = nil, bytes = nil)
    transaction do
      if bytes
        (logo || build_logo).update!(content_type:, data: bytes, updated_at: Time.current)
        update!(logo_updated_at: logo.updated_at)
      else
        OrganizationLogo.where(organization_id: id).delete_all
        update!(logo_updated_at: nil)
      end
    end
  end

  def admin?(user)
    memberships.exists?(user_id: user.id, role: "admin")
  end

  def member?(user)
    memberships.exists?(user_id: user.id)
  end
end
