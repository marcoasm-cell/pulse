# Base class of the git host clients, which check a token and find who it
# belongs to (`owner`: Owner). They reuse the tracker clients' HTTP plumbing (Trackers.transport,
# Trackers::Error).
class GitHosts::Client < Trackers::Client
  # The web URL of the public service; nil when the user must give their instance's.
  DEFAULT_URL = nil
  # The username git sends with the token over HTTPS; nil uses the account.
  GIT_USERNAME = nil

  # The token's owner: `account` (the username) and who git commits are by,
  # `name` and `email` (nil when the host doesn't say).
  Owner = Data.define(:account, :name, :email)

  def initialize(git_host) # rubocop:disable Lint/MissingSuper -- no username, and the API URL differs
    @source = git_host.source
    @web_url = (git_host.base_url.presence || self.class::DEFAULT_URL).delete_suffix("/")
    @base_url = api_url(@web_url)
    @token = git_host.token
  end

  def owner
    raise NotImplementedError
  end

  private
    # Where the host's API lives, from its web URL.
    def api_url(web_url) = web_url
end
