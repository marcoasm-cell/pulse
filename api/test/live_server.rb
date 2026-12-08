# A live app for LiveAppsTest: listens on $PORT and answers every request with
# what it got (request line, headers, body) and some of its environment, as
# JSON. An upgraded connection (Upgrade header) echoes what it gets, uppercased.
# `exit <n>` as its first argument exits right away with status n.
require "json"
require "socket"

abort "no PORT" unless ENV["PORT"]
if ARGV[0] == "exit"
  puts "exiting"
  exit Integer(ARGV[1])
end

$stdout.sync = true
server = TCPServer.new("127.0.0.1", Integer(ENV["PORT"]))
puts "listening on #{ENV["PORT"]}"
loop do
  Thread.new(server.accept) do |c|
    head = +""
    while (line = c.gets)
      head << line
      break if line == "\r\n"
    end
    request, *lines = head.split("\r\n")
    headers = lines.to_h { |l| k, v = l.split(": ", 2); [ k.downcase, v ] }
    body = c.read(headers["content-length"].to_i).to_s
    if headers["upgrade"]
      c.write "HTTP/1.1 101 Switching Protocols\r\nUpgrade: #{headers["upgrade"]}\r\nConnection: Upgrade\r\n\r\n"
      loop { c.write(c.readpartial(1024).upcase) }
    else
      out = JSON.generate(request:, headers:, body:,
        env: ENV.to_h.slice("PORT", "PULSE_LIVE_URL", "PULSE_LIVE_HOST"))
      c.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{out.bytesize}\r\n" \
        "Connection: close\r\n\r\n#{out}"
    end
  rescue EOFError, IOError, SystemCallError
    nil
  ensure
    c.close
  end
end
