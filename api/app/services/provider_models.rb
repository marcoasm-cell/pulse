# The models to suggest in the model pickers, as `[{ id:, name: }]`: those the
# user set for the provider in their settings, or else a default list. Any
# other model can still be typed.
module ProviderModels
  DEFAULTS = {
    "claude_code" => [
      { id: "claude-opus-5-5", name: "Claude Opus 5.5" },
      { id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5" },
      { id: "claude-haiku-5-5", name: "Claude Haiku 5.5" },
      { id: "claude-fable-5-2", name: "Claude Fable 5.2" }
    ],
    "gemini" => [
      { id: "gemini-3-pro-preview", name: "Gemini 3 Pro (preview)" },
      { id: "gemini-3-flash-preview", name: "Gemini 3 Flash (preview)" },
      { id: "gemini-2.5-pro", name: "Gemini 2.5 Pro" },
      { id: "gemini-2.5-flash", name: "Gemini 2.5 Flash" },
      { id: "gemini-2.5-flash-lite", name: "Gemini 2.5 Flash-Lite" }
    ]
  }.freeze
  MAX_MODELS = 50
  MAX_LENGTH = 200

  class << self
    # `settings` may be nil (no settings saved yet).
    def list(provider, settings = nil)
      custom = settings&.models&.[](provider)
      return DEFAULTS.fetch(provider, []) if custom.nil?

      custom.map { |m| { id: m["id"], name: m["name"] } }
    end

    # Every provider's list, keyed by provider.
    def all(settings = nil)
      UserSettings::PROVIDERS.index_with { |p| list(p, settings) }
    end
  end
end
