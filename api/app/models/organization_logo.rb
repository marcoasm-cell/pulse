# An organization's logo (see Organization#logo=).
class OrganizationLogo < ApplicationRecord
  # File extension by content type. No SVG: it can carry scripts.
  TYPES = { "image/png" => "png", "image/jpeg" => "jpg", "image/gif" => "gif", "image/webp" => "webp" }.freeze
  MAX_BYTES = 1024 * 1024

  self.primary_key = :organization_id

  belongs_to :organization

  validates :content_type, inclusion: { in: TYPES.keys }
  validates :data, presence: true

  def filename = "logo.#{TYPES.fetch(content_type)}"
end
