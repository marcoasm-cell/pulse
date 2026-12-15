# A user's HTTPS credentials for a git host (github.com, gitlab.com or a
# self-hosted GitHub, GitLab or Gitea), used to clone, pull and push the
# repositories on that host. A user can connect several for the same host (e.g.
# two accounts); each project picks the one it uses.
class GitHost < ApplicationRecord
  # Connected in one organization, for its projects only: a user can connect
  # different accounts (tokens) in each of theirs.
  belongs_to :organization
  belongs_to :user
  has_many :projects

  validates :source, inclusion: { in: GitHosts::SOURCES }
  # What it's shown as, e.g. when a project picks one.
  validates :name, presence: true, length: { maximum: 100 }
  validates :name, uniqueness: { scope: %i[organization_id user_id], case_sensitive: false }, if: -> { name.present? }
  validate :base_url_is_https, if: -> { base_url.present? }
  validate :base_url_required, if: -> { GitHosts::SOURCES.include?(source) }
  validate :host_unchanged_while_used, on: :update

  # `host[:port]`, kept in sync with base_url: what repository URLs are matched on.
  before_validation { self.host = origin&.delete_prefix("https://") }
  # Without one, the user's first organization.
  before_validation(on: :create) { self.organization ||= user&.default_organization }

  # Access token, encrypted at rest; never sent back to clients.
  def token
    token_encrypted && Pulse.cipher.decrypt(token_encrypted)
  end

  def token=(value)
    self.token_encrypted = value && Pulse.cipher.encrypt(value)
  end

  def name=(value)
    super(value&.strip)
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

  # Who the commits of projects using it are authored by: the token's owner,
  # nil when it isn't known (connected before it was looked up, or no email).
  def commit_author
    Git::Identity.new(name: author_name.presence || account, email: author_email) if author_email.present?
  end

  def as_json(*)
    { id:, organization_id:, name:, source:, base_url:, host:, account:, has_token: token_encrypted.present?, updated_at: }
  end

  private
    def client_class
      GitHosts::CLIENTS.fetch(source)
    end

    # Repository URLs must be https:// (see ProjectsController#create), so the host's must be too.
    def base_url_is_https
      errors.add(:base_url, "must be an https URL") unless GitHosts.origin(base_url)
    end

    # Its projects' repositories are on this host.
    def host_unchanged_while_used
      return unless will_save_change_to_host? && projects.exists?

      errors.add(:base_url, "can't move to another host while projects use this connection")
    end

    def base_url_required
      errors.add(:base_url, "is required") if client_class::DEFAULT_URL.nil? && base_url.blank?
    end
end
