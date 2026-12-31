# The models a provider's API lists for the user's token, as `[{ id:, name: }]`,
# to suggest in the model pickers. Without a token, or when the API can't list
# them (a Claude OAuth token may not be accepted), a fixed list instead.
module ProviderModels
  FALLBACK = {
    "claude_code" => [
      { id: "claude-opus-5-5", name: "Claude Opus 5.5" },
      { id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5" },
      { id: "claude-haiku-5-5", name: "Claude Haiku 5.5" }
    ],
    "gemini" => []
  }.freeze
  CACHE_TTL = 1.hour
  MAX_PAGES = 10

  class << self
    # Runs use the user's one token whatever their provider (AgentRunner.token_env),
    # so an Anthropic token isn't sent to Google, nor another one to Anthropic.
    def list(provider, token)
      return FALLBACK.fetch(provider) if token.blank? || token.start_with?("sk-ant-") != (provider == "claude_code")

      key = [ "provider_models", provider, Digest::SHA256.hexdigest(token) ]
      Rails.cache.fetch(key, expires_in: CACHE_TTL) { fetch(provider, token) }
    rescue Trackers::Error, JSON::ParserError, KeyError, TypeError, NoMethodError => e
      Rails.logger.info("provider models unavailable: provider=#{provider} #{e.class}: #{e.message}")
      FALLBACK.fetch(provider, [])
    end

    private

    def fetch(provider, token)
      models = provider == "gemini" ? gemini(token) : anthropic(token)
      raise KeyError, "no models listed" if models.empty?

      models
    end

    # https://docs.anthropic.com/en/api/models-list
    def anthropic(token)
      headers = { "x-api-key" => token, "anthropic-version" => "2023-06-01" }
      pages("https://api.anthropic.com/v1/models", { limit: 1000 }, :after_id, headers) do |data|
        models = data.fetch("data").map { |m| { id: m.fetch("id"), name: m["display_name"].presence || m.fetch("id") } }
        [ models, data["has_more"] ? data["last_id"] : nil ]
      end
    end

    # https://ai.google.dev/api/models#method:-models.list; only those that
    # generate content (not embeddings and the like).
    def gemini(token)
      headers = { "x-goog-api-key" => token }
      pages("https://generativelanguage.googleapis.com/v1beta/models", { pageSize: 1000 }, :pageToken, headers) do |data|
        models = data.fetch("models", []).filter_map do |m|
          next unless Array(m["supportedGenerationMethods"]).include?("generateContent")

          id = m.fetch("name").delete_prefix("models/")
          { id:, name: m["displayName"].presence || id }
        end
        [ models, data["nextPageToken"].presence ]
      end
    end

    # Loads `url` page by page: the block returns each page's models and the
    # cursor for the next one (sent as `cursor_param`), nil after the last.
    def pages(url, query, cursor_param, headers)
      models = []
      cursor = nil
      MAX_PAGES.times do
        uri = URI(url)
        uri.query = URI.encode_www_form(cursor ? query.merge(cursor_param => cursor) : query)
        status, body = Trackers.transport.call(:get, uri, headers, nil)
        raise Trackers::Error, "HTTP #{status}" unless status == 200

        page, cursor = yield JSON.parse(body)
        models.concat(page)
        break unless cursor
      end
      models.uniq { |m| m[:id] }
    end
  end
end
