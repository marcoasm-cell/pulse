# Base class of the tracker clients.
class Trackers::Client
  # How many tasks are loaded from each tracker.
  LIMIT = 100
  # The service's public URL; nil when the user must give their site's.
  DEFAULT_URL = nil
  # Whether `username` is needed besides the token.
  REQUIRES_USERNAME = false

  def initialize(integration)
    @source = integration.source
    @base_url = (integration.base_url.presence || self.class::DEFAULT_URL).delete_suffix("/")
    @username = integration.username
    @token = integration.token
  end

  # Checks the credentials and returns who they belong to.
  def account
    raise NotImplementedError
  end

  # The open tasks assigned to the token's owner, at most LIMIT.
  def tasks
    raise NotImplementedError
  end

  # The projects the token's owner can see, by name, at most LIMIT.
  def projects
    raise NotImplementedError
  end

  private
    def auth_headers
      raise NotImplementedError
    end

    def get(path, query = {})
      request(:get, path, query:)
    end

    def post(path, body)
      request(:post, path, body: body.to_json)
    end

    def request(method, path, query: {}, body: nil)
      uri = URI("#{@base_url}#{path}")
      uri.query = URI.encode_www_form(query) if query.any?
      status, text = Trackers.transport.call(method, uri, auth_headers, body)
      case status
      when 200..299 then JSON.parse(text)
      when 401, 403 then raise Trackers::Error, "access denied (HTTP #{status}); check the credentials"
      when 404 then raise Trackers::Error, "not found (HTTP 404); check the URL"
      else raise Trackers::Error, "HTTP #{status}"
      end
    rescue JSON::ParserError
      raise Trackers::Error, "unexpected response (not JSON); check the URL"
    end

    def task(project_id:, **attrs)
      Trackers::Task.new(source: @source, project_id: project_id&.to_s, **attrs.merge(updated_at: utc(attrs[:updated_at])))
    end

    def project(id:, name:)
      Trackers::Project.new(id: id.to_s, name:)
    end

    def sorted(projects)
      projects.sort_by { |p| p.name.to_s.downcase }
    end

    def utc(time)
      Time.zone.parse(time.to_s)&.utc&.iso8601
    rescue ArgumentError
      nil
    end

    def basic(user, password)
      "Basic #{[ "#{user}:#{password}" ].pack("m0")}"
    end
end
