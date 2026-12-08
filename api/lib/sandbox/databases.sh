# Starts a project's temporary databases inside its sandbox, then runs the
# command (see SandboxDatabases). Run by sh as
#   sh -c "<this script>" pulse-databases "postgres mysql" command args...
# The databases live in /tmp, the sandbox's own tmpfs: they start empty, and
# are gone with the sandbox, whose PID namespace dies with the command.
#
# Pulse passes the connection details in the environment (PGPORT, PGPASSWORD,
# MYSQL_TCP_PORT, MYSQL_PWD...): both listen on 127.0.0.1 with the `app` user
# and its password, and have an `app` database. `app` can create others (tests).
set -eu

engines=$1
shift
root=${PULSE_DB_ROOT:-/tmp/pulse-databases}
mkdir -p "$root"
chmod 700 "$root"

say() { printf 'pulse: %s\n' "$*" >&2; }

# Gives up with the end of the server's log.
fail() {
    say "$1"
    if [ -n "${2:-}" ] && [ -f "$2" ]; then tail -n 20 "$2" >&2; fi
    exit 1
}

# The newest of the installed PostgreSQL versions (Debian, Ubuntu), or the PATH.
pg_bin() {
    for dir in /usr/lib/postgresql/*/bin /usr/pgsql-*/bin; do
        [ -x "$dir/initdb" ] && echo "$dir"
    done | sort -V | tail -n 1
}

start_postgres() {
    bin=$(pg_bin)
    if [ -z "$bin" ]; then
        bin=$(command -v initdb 2>/dev/null || true)
        [ -n "$bin" ] || fail "PostgreSQL isn't installed on the server (initdb not found)"
        bin=$(dirname "$bin")
    fi
    dir=$root/postgres
    mkdir -p "$dir"
    printf '%s\n' "$PGPASSWORD" > "$dir/password"
    "$bin/initdb" -D "$dir/data" -U "$PGUSER" --pwfile="$dir/password" --auth-local=trust \
        --auth-host=scram-sha-256 -E UTF8 --no-locale --no-sync > "$dir/initdb.log" 2>&1 ||
        fail "PostgreSQL: initdb failed" "$dir/initdb.log"
    rm -f "$dir/password"
    # Speed over durability: the data goes away anyway. mmap dynamic shared
    # memory, since the sandbox's /dev/shm may not be usable.
    "$bin/pg_ctl" -D "$dir/data" -l "$dir/server.log" -w -t 60 -o "-c listen_addresses=127.0.0.1 -p $PGPORT \
-c unix_socket_directories=$dir -c fsync=off -c synchronous_commit=off -c full_page_writes=off \
-c dynamic_shared_memory_type=mmap -c max_connections=50 -c shared_buffers=32MB" start > /dev/null 2>&1 ||
        fail "PostgreSQL didn't start" "$dir/server.log"
    "$bin/createdb" -h "$dir" -p "$PGPORT" -U "$PGUSER" "$PGDATABASE" > /dev/null 2>&1 ||
        fail "PostgreSQL: could not create the $PGDATABASE database" "$dir/server.log"
    say "PostgreSQL ready on 127.0.0.1:$PGPORT, database $PGDATABASE (POSTGRES_URL)"
}

# The client as root over the socket, not as the app (MYSQL_PWD, MYSQL_HOST...).
root_sql() {
    env -u MYSQL_PWD -u MYSQL_HOST -u MYSQL_TCP_PORT "$client" --no-defaults --protocol=socket --socket="$sock" -uroot "$@"
}

start_mysql() {
    server=$(command -v mariadbd 2>/dev/null || command -v mysqld 2>/dev/null ||
        ls /usr/sbin/mariadbd /usr/sbin/mysqld /usr/libexec/mysqld 2>/dev/null | head -n 1 || true)
    [ -n "$server" ] || fail "MySQL/MariaDB isn't installed on the server (mariadbd or mysqld not found)"
    client=$(command -v mariadb 2>/dev/null || command -v mysql 2>/dev/null || true)
    [ -n "$client" ] || fail "MySQL/MariaDB client isn't installed on the server (mariadb or mysql not found)"
    dir=$root/mysql
    sock=$dir/mysql.sock
    mkdir -p "$dir/tmp" "$dir/files"
    # Its options for MySQL or MariaDB, which don't take the same ones.
    if "$server" --version 2>/dev/null | grep -qi mariadb; then
        install=$(command -v mariadb-install-db 2>/dev/null || command -v mysql_install_db 2>/dev/null || true)
        [ -n "$install" ] || fail "MariaDB: mariadb-install-db not found"
        "$install" --no-defaults --datadir="$dir/data" --auth-root-authentication-method=normal \
            --skip-test-db --skip-name-resolve > "$dir/init.log" 2>&1 || fail "MariaDB: install-db failed" "$dir/init.log"
        flavour="--skip-log-bin"
    else
        "$server" --no-defaults --initialize-insecure --datadir="$dir/data" --log-error="$dir/init.log" > /dev/null 2>&1 ||
            fail "MySQL: --initialize failed" "$dir/init.log"
        # No X Protocol listener (port 33060, shared by every sandbox).
        flavour="--mysqlx=OFF --disable-log-bin"
    fi
    # shellcheck disable=SC2086
    "$server" --no-defaults --datadir="$dir/data" --socket="$sock" --port="$MYSQL_TCP_PORT" \
        --bind-address=127.0.0.1 --pid-file="$dir/mysqld.pid" --log-error="$dir/server.log" --tmpdir="$dir/tmp" --secure-file-priv="$dir/files" \
        --skip-name-resolve --performance-schema=OFF --innodb-buffer-pool-size=32M --innodb-flush-log-at-trx-commit=0 \
        --character-set-server=utf8mb4 $flavour > /dev/null 2>&1 &
    tries=0
    until root_sql -e "SELECT 1" > /dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -lt 300 ] || fail "MySQL/MariaDB didn't start" "$dir/server.log"
        kill -0 $! 2> /dev/null || fail "MySQL/MariaDB didn't start" "$dir/server.log"
        sleep 0.2
    done
    root_sql > "$dir/setup.log" 2>&1 <<SQL || fail "MySQL/MariaDB: could not create the $MYSQL_DATABASE database" "$dir/setup.log"
CREATE DATABASE \`$MYSQL_DATABASE\`;
CREATE USER '$MYSQL_USER'@'%' IDENTIFIED BY '$MYSQL_PWD';
CREATE USER '$MYSQL_USER'@'localhost' IDENTIFIED BY '$MYSQL_PWD';
GRANT ALL ON *.* TO '$MYSQL_USER'@'%' WITH GRANT OPTION;
GRANT ALL ON *.* TO '$MYSQL_USER'@'localhost' WITH GRANT OPTION;
SQL
    say "MySQL ready on 127.0.0.1:$MYSQL_TCP_PORT, database $MYSQL_DATABASE (MYSQL_URL)"
}

for engine in $engines; do
    case "$engine" in
        postgres) start_postgres ;;
        mysql) start_mysql ;;
        *) fail "unknown database: $engine" ;;
    esac
done

exec "$@"
