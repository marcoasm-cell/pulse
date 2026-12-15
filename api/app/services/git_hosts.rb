# The git hosts users connect in their settings for HTTPS repositories. Each
# project uses the one it's linked to, which must be on its repository's host,
# so a token is never sent to another host.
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

  # The user's connections in the organization that can be used for a
  # repository URL: those on its host. None for SSH URLs (they use the server's keys).
  def for_url(user, organization, url)
    origin = origin(url) or return GitHost.none
    user.git_hosts.where(organization_id: organization.id, host: origin.delete_prefix("https://")).order(:id)
  end

  # The public hosts whose kind is known without a connection.
  PUBLIC = { "github.com" => "github", "gitlab.com" => "gitlab" }.freeze

  # Where a commit is shown on the repository's website: for the project's git
  # host, or github.com / gitlab.com (SSH URLs too). nil when unknown.
  def commit_url(project, sha)
    web = web_url(project.repo_url) or return
    source = project.git_host&.source || PUBLIC[URI(web).host] or return
    "#{web}#{source == "gitlab" ? "/-/commit/" : "/commit/"}#{sha}"
  end

  # `https://host[:port]/org/repo` of a repository URL, without credentials
  # or `.git`: https://, ssh:// (the SSH port dropped) or `git@host:org/repo`.
  def web_url(url)
    url = url.to_s.strip
    host, path = if (m = url.match(%r{\A(?:[^@/]+@)?([^:/]+):(?!//)(.+)\z}))
      [ m[1], m[2] ]
    else
      uri = URI.parse(url)
      return unless %w[https ssh].include?(uri.scheme) && uri.host.present?

      [ uri.scheme == "https" && uri.port != 443 ? "#{uri.host}:#{uri.port}" : uri.host, uri.path ]
    end
    path = path.delete_prefix("/").delete_suffix("/").delete_suffix(".git")
    "https://#{host.downcase}/#{path}" if path.present?
  rescue URI::InvalidURIError
    nil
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
