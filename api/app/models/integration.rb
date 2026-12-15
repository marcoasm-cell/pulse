# A user's connection to a task tracker (Jira, Trello...), used to load the
# tasks assigned to them. Connected in one organization: a user can connect a
# different account (token) of the same tracker in each of theirs.
class Integration < ApplicationRecord
  belongs_to :organization
  belongs_to :user

  validates :source, inclusion: { in: Trackers::SOURCES }
  validate :base_url_is_http, if: -> { base_url.present? }
  validate :required_fields, if: -> { Trackers::SOURCES.include?(source) }

  # Without one, the user's first organization.
  before_validation(on: :create) { self.organization ||= user&.default_organization }

  # API token, encrypted at rest; never sent back to clients.
  def token
    token_encrypted && Pulse.cipher.decrypt(token_encrypted)
  end

  def token=(value)
    self.token_encrypted = value && Pulse.cipher.encrypt(value)
  end

  def client
    Trackers.client(self)
  end

  def as_json(*)
    { source:, organization_id:, base_url:, username:, account:, has_token: token_encrypted.present?, updated_at: }
  end

  private
    def base_url_is_http
      uri = URI.parse(base_url)
      errors.add(:base_url, "must be an http(s) URL") unless uri.is_a?(URI::HTTP) && uri.host.present?
    rescue URI::InvalidURIError
      errors.add(:base_url, "must be an http(s) URL")
    end

    def required_fields
      klass = Trackers::CLIENTS.fetch(source)
      errors.add(:base_url, "is required") if klass::DEFAULT_URL.nil? && base_url.blank?
      errors.add(:username, "is required") if klass::REQUIRES_USERNAME && username.blank?
    end
end
