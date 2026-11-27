class UserSettings < ApplicationRecord
  PROVIDERS = %w[claude_code gemini].freeze

  self.table_name = "user_settings"
  self.primary_key = "user_id"

  belongs_to :user

  # Provider API/OAuth token, encrypted at rest; never sent back to clients.
  def token
    token_encrypted && Pulse.cipher.decrypt(token_encrypted)
  end

  def token=(value)
    self.token_encrypted = value && Pulse.cipher.encrypt(value)
  end

  def as_json(*)
    { provider:, model:, has_token: token_encrypted.present?, updated_at: }
  end
end
