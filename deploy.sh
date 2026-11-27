#!/bin/bash
# Deploy Pulse on the server. Run from anywhere:
#   ssh <server> /var/www/pulse/deploy.sh
#
# Pulls the latest code, rebuilds the image (web app + API) and restarts the
# container. Migrations run when Pulse starts (bin/pulse -> db:migrate).
# Data stays in the Docker volumes. Never run `docker compose down -v`.
#
# First deploy creates .env (DB password) and docker/config.toml (secrets);
# both stay on the server only.
set -euo pipefail

cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "==> Creating .env"
  echo "DB_PASSWORD=$(head -c 32 /dev/urandom | base64 | tr -d '\n/+=')" > .env
  chmod 600 .env
fi

if [ ! -f docker/config.toml ]; then
  echo "==> Creating docker/config.toml (edit it, e.g. allow_registration, then re-run)"
  sed -e "s|CHANGE_ME_ENCRYPTION_KEY|$(head -c 32 /dev/urandom | base64)|" \
      -e "s|CHANGE_ME_JWT_SECRET|$(head -c 48 /dev/urandom | base64 | tr -d '\n/+=')|" \
      docker/config.example.toml > docker/config.toml
  chmod 644 docker/config.toml   # read by uid 1000 inside the container
fi

echo "==> Pulling latest code"
git pull --ff-only

echo "==> Rebuilding and restarting"
docker compose up -d --build
docker image prune -f

echo "==> Waiting for health check"
for _ in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:3020/healthz >/dev/null 2>&1; then
    echo "==> Deploy done"
    exit 0
  fi
  sleep 2
done

echo "Pulse did not answer on /healthz after 60s. Logs:" >&2
docker compose logs --tail=50 pulse >&2
exit 1
