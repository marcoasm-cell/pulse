require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative "../lib/pulse/settings"
require_relative "../lib/pulse/cipher"
require_relative "../lib/pulse/version"
require_relative "../lib/pulse/web_app"
require_relative "../lib/pulse/cors"
require_relative "../lib/pulse/live_proxy"

module Pulse
  def self.settings
    Settings.current
  end

  def self.cipher
    @cipher ||= Cipher.new(settings.encryption_key)
  end

  # Cancellation events for the agent runs in progress in this process, by run id.
  def self.running
    @running ||= Concurrent::Map.new
  end

  # The live apps running in this process (LiveAppProcess), by project id, and
  # the tickets that open them (see LiveApps).
  def self.live_apps
    @live_apps ||= Concurrent::Map.new
  end

  def self.live_tickets
    @live_tickets ||= Concurrent::Map.new
  end

  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # lib/pulse is required above and isn't reloaded.
    config.autoload_lib(ignore: %w[assets tasks pulse])

    config.api_only = true
    config.time_zone = "UTC"

    # No cookies or sessions; Rails still wants a secret.
    config.secret_key_base = OpenSSL::Digest::SHA256.hexdigest("pulse:#{Pulse.settings.jwt_secret}")

    # The web app is built into web/build next to the API (also in the installed package).
    config.middleware.use Pulse::WebApp, File.expand_path("../../web/build", __dir__)
    # Before everything else so preflight requests never reach the router.
    config.middleware.insert_before 0, Pulse::Cors
    # Before that: requests for a live app's host (<slug>.<[live] domain>) are
    # the app's, never Pulse's.
    config.middleware.insert_before 0, Pulse::LiveProxy
  end
end
