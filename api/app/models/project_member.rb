# A user assigned to a project by an admin.
class ProjectMember < ApplicationRecord
  PERMISSIONS = %w[reader developer maintainer].freeze

  self.primary_key = %i[project_id user_id]

  belongs_to :project
  belongs_to :user
end
