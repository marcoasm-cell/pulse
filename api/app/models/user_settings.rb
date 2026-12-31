class UserSettings < ApplicationRecord
  PROVIDERS = %w[claude_code gemini].freeze

  self.table_name = "user_settings"
  self.primary_key = "user_id"

  belongs_to :user

  validate :models_are_valid

  # Provider API/OAuth token, encrypted at rest; never sent back to clients.
  def token
    token_encrypted && Pulse.cipher.decrypt(token_encrypted)
  end

  def token=(value)
    self.token_encrypted = value && Pulse.cipher.encrypt(value)
  end

  # Replaces the model list of the providers in `lists` (`{ provider => [{ id, name }] }`);
  # nil for a provider goes back to its default list (see ProviderModels).
  # Blank ids are dropped and an empty name is the id.
  def models_for=(lists)
    lists = lists.respond_to?(:to_unsafe_h) ? lists.to_unsafe_h : lists.to_h
    updated = models.dup
    lists.each do |provider, list|
      provider = provider.to_s
      if list.nil?
        updated.delete(provider)
        next
      end
      updated[provider] = Array(list).filter_map do |m|
        m = m.respond_to?(:to_unsafe_h) ? m.to_unsafe_h : m.to_h
        id = m["id"].to_s.strip
        next if id.empty?

        { "id" => id, "name" => m["name"].to_s.strip.presence || id }
      end
    end
    self.models = updated
  end

  def as_json(*)
    { provider:, model:, has_token: token_encrypted.present?, models: ProviderModels.all(self), updated_at: }
  end

  private
    def models_are_valid
      models.each do |provider, list|
        unless PROVIDERS.include?(provider)
          errors.add(:models, "provider must be one of: #{PROVIDERS.join(", ")}")
          next
        end
        if list.size > ProviderModels::MAX_MODELS
          errors.add(:models, "can't be more than #{ProviderModels::MAX_MODELS} per provider")
        end
        if list.any? { |m| m["id"].length > ProviderModels::MAX_LENGTH || m["name"].length > ProviderModels::MAX_LENGTH }
          errors.add(:models, "ids and names can be at most #{ProviderModels::MAX_LENGTH} characters")
        end
        ids = list.map { |m| m["id"] }
        dups = ids.select { |id| ids.count(id) > 1 }.uniq
        errors.add(:models, "ids must be unique: #{dups.join(", ")}") if dups.any?
      end
    end
end
