require "net/http"

# Sends one request and returns `[status, body]`; connection problems become
# Trackers::Error.
class Trackers::Transport
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 20

  def call(method, uri, headers, body)
    req = (method == :post ? Net::HTTP::Post : Net::HTTP::Get).new(uri, { "Accept" => "application/json" }.merge(headers))
    if body
      req.body = body
      req["Content-Type"] = "application/json"
    end
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
      open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) { |http| http.request(req) }
    [ res.code.to_i, res.body.to_s ]
  rescue SocketError, SystemCallError, IOError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError => e
    raise Trackers::Error, "connection to #{uri.host} failed: #{e.message}"
  end
end
