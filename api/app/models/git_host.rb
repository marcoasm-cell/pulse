# A user's HTTPS credentials for a git host (github.com, gitlab.com or a
# self-hosted GitHub, GitLab or Gitea), used to clone, pull and push the
# repositories on that host. One connection per host.
class GitHost < ApplicationRecord
  belongs_to :user

  validates :source, inclusion: { in: GitHosts::SOURCES }
  validate :base_url_is_https, if: -> { base_url.present? }
  validate :base_url_required, if: -> { GitHosts::SOURCES.include?(source) }
  validates :host, uniqueness: { scope: :user_id, message: "is already connected" }, if: -> { host.present? }

  # `host[:port]`, kept in sync with base_url: what repository URLs are matched on.
  before_validation { self.host = origin&.delete_prefix("https://") }

  # Access token, encrypted at rest; never sent back to clients.
  def token
    token_encrypted && Pulse.cipher.decrypt(token_encrypted)
  end

  def token=(value)
    self.token_encrypted = value && Pulse.cipher.encrypt(value)
  end

  # Hosts are case-insensitive: keep them lowercase.
  def base_url=(value)
    uri = URI.parse(value.to_s) if value.present?
    uri.host = uri.host.downcase if uri&.host
    super(uri&.to_s || value)
  rescue URI::InvalidURIError
    super
  end

  def client
    GitHosts.client(self)
  end

  # `https://host[:port]` of the instance.
  def origin
    return unless GitHosts::SOURCES.include?(source)

    GitHosts.origin(base_url.presence || client_class::DEFAULT_URL)
  end

  # Credentials git sends, only to this host.
  def git_auth
    Git::Auth.new(username: client_class::GIT_USERNAME || account, token:, url: "#{origin}/")
  end

  def as_json(*)
    { id:, source:, base_url:, host:, account:, has_token: token_encrypted.present?, updated_at: }
  end

  private
    def client_class
      GitHosts::CLIENTS.fetch(source)
    end

    # Repository URLs must be https:// (see ProjectsController#create), so the host's must be too.
    def base_url_is_https
      errors.add(:base_url, "must be an https URL") unless GitHosts.origin(base_url)
    end

    def base_url_required
      errors.add(:base_url, "is required") if client_class::DEFAULT_URL.nil? && base_url.blank?
    end
end
