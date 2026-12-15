# Base class of the git host clients, which check a token and find who it
# belongs to (`owner`: Owner), and create repositories (`create_repo`). They reuse the tracker clients' HTTP plumbing (Trackers.transport,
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

  # Creates a repository called `name` in the token's account, with a first
  # commit on `main` (or the host's default branch) and a `dev` branch from it,
  # and returns its HTTPS clone URL. `dev` is best effort: the clone creates it
  # from `main` when it's missing.
  def create_repo(name, private:)
    repo = begin
      new_repo(name, private:)
    rescue Trackers::Error => e
      raise unless e.message.match?(/\AHTTP (400|409|422)\z/)

      raise Trackers::Error, "#{e.message}; a repository called #{name} may already exist, or the name isn't allowed"
    end
    begin
      create_work_branch(repo)
    rescue Trackers::Error => e
      Rails.logger.warn("could not create #{Project::WORK_BRANCH} in #{repo[:url]}: #{e.message}")
    end
    repo[:url]
  end

  private
    # Where the host's API lives, from its web URL.
    def api_url(web_url) = web_url

    # Creates the repository; returns {url:, branch:, ...} with what
    # create_work_branch needs.
    def new_repo(name, private:)
      raise NotImplementedError
    end

    def create_work_branch(repo)
      raise NotImplementedError
    end
end
