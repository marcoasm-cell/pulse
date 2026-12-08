require "socket"

# A project's temporary databases (Project#databases): started inside the
# sandbox before its agent runs, commands, terminals and live app, by
# lib/sandbox/databases.sh, then gone with the sandbox. Each sandbox gets its
# own, empty, with a random password, on 127.0.0.1 and a free port.
#
# The command finds them in its environment: DATABASE_URL (the first of the
# project's databases), POSTGRES_URL and libpq's PG* variables, MYSQL_URL and
# the MySQL client's MYSQL_HOST, MYSQL_TCP_PORT and MYSQL_PWD. The `app` user
# owns the `app` database and can create others (e.g. a test database).
module SandboxDatabases
  ENGINES = %w[postgres mysql].freeze
  USER = "app".freeze
  DATABASE = "app".freeze
  SCRIPT = File.read(File.expand_path("../../lib/sandbox/databases.sh", __dir__)).freeze

  module_function

  # [env, argv]: `argv` run after the databases start, with their connection
  # details in `env`.
  def wrap(engines, argv)
    [ env(engines), [ "/bin/sh", "-c", SCRIPT, "pulse-databases", engines.join(" "), *argv ] ]
  end

  def env(engines)
    password = SecureRandom.alphanumeric(24)
    engines.each_with_object({}) do |engine, vars|
      port = free_port
      url = "#{engine}://#{USER}:#{password}@127.0.0.1:#{port}/#{DATABASE}"
      case engine
      when "postgres"
        vars.merge!("POSTGRES_URL" => url, "PGHOST" => "127.0.0.1", "PGPORT" => port.to_s, "PGUSER" => USER,
          "PGPASSWORD" => password, "PGDATABASE" => DATABASE)
      when "mysql"
        vars.merge!("MYSQL_URL" => url, "MYSQL_HOST" => "127.0.0.1", "MYSQL_TCP_PORT" => port.to_s, "MYSQL_USER" => USER,
          "MYSQL_PWD" => password, "MYSQL_DATABASE" => DATABASE)
      else raise ArgumentError, "unknown database #{engine.inspect}"
      end
      vars["DATABASE_URL"] ||= url
    end
  end

  # A port nothing listens on right now. The sandboxes share Pulse's network,
  # so every database gets its own.
  def free_port
    TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
  end

  # What an agent is told about them, so it knows it can use them.
  def prompt_note(engines)
    return if engines.blank?

    names = { "postgres" => "PostgreSQL in POSTGRES_URL", "mysql" => "MySQL in MYSQL_URL" }
    "Temporary databases are running for this run, empty and thrown away afterwards: " \
      "#{engines.map { |e| names.fetch(e) }.join(" and ")}, the first also in DATABASE_URL. " \
      "Their user can create more databases, e.g. for tests."
  end
end
