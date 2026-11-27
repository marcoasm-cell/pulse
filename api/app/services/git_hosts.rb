# The git hosts users connect in their settings for HTTPS repositories. Each
# repository uses the connection whose host matches its URL, so a token is
# never sent to another host.
module GitHosts
  CLIENTS = {
    "github" => GitHosts::Github,
    "gitlab" => GitHosts::Gitlab,
    "gitea" => GitHosts::Gitea
  }.freeze
  SOURCES = CLIENTS.keys.freeze

  module_function

  def client(git_host)
    CLIENTS.fetch(git_host.source).new(git_host)
  end

  # The credentials for an HTTPS repository URL from the user's connected hosts;
  # none for SSH URLs (they use the server's keys) or when no host matches.
  def auth_for(user, url)
    origin = origin(url) or return Git::NO_AUTH
    user.git_hosts.find_by(host: origin.delete_prefix("https://"))&.git_auth || Git::NO_AUTH
  end

  # `https://host[:port]` of an HTTPS URL, nil for anything else.
  def origin(url)
    uri = URI.parse(url.to_s)
    return unless uri.is_a?(URI::HTTPS) && uri.host.present?

    "https://#{uri.host.downcase}#{":#{uri.port}" unless uri.port == 443}"
  rescue URI::InvalidURIError
    nil
  end
end
