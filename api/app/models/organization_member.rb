# A user's membership of an organization. Admins see and manage everything in
# it (its users, every project); members the projects they own or are assigned to.
class OrganizationMember < ApplicationRecord
  ROLES = %w[admin member].freeze

  self.primary_key = %i[organization_id user_id]

  enum :role, ROLES.index_by(&:itself)

  belongs_to :organization
  belongs_to :user

  # The organization as its member sees it, with their role in it.
  # `logo_updated_at` is null without a logo (see Api::OrganizationsController#logo).
  def organization_json
    { id: organization.id, name: organization.name, role:, logo_updated_at: organization.logo_updated_at }
  end
end
