# syntax=docker/dockerfile:1
# Production image for Pulse: the Rails API, which also serves the web app
# (web/build) on the same port, plus git and the agent CLIs it runs.
#   docker build -t pulse .
# See docker-compose.yml and deploy.sh for how it runs on the server.

ARG RUBY_VERSION=4.0.9
ARG NODE_VERSION=22

# --- Web app (SvelteKit static build) ---
FROM node:${NODE_VERSION}-slim AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

# --- Node runtime for the agent CLIs (copied into the final image) ---
FROM node:${NODE_VERSION}-slim AS node

# --- Ruby base ---
FROM docker.io/library/ruby:${RUBY_VERSION}-slim AS base
WORKDIR /app/api
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
        ca-certificates curl git openssh-client bubblewrap libjemalloc2 libpq5 libyaml-0-2 libffi8 && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
ENV RAILS_ENV=production \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_PATH=/usr/local/bundle \
    BUNDLE_WITHOUT="development test" \
    LD_PRELOAD=/usr/local/lib/libjemalloc.so

# --- Gems ---
FROM base AS build
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential libpq-dev libyaml-dev libffi-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
COPY api/Gemfile api/Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git
COPY api/ ./
RUN bundle exec bootsnap precompile -j 1 --gemfile app/ lib/

# --- Final image ---
FROM base

# Node + npm from the official image, then the CLIs Pulse runs for agent runs.
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && \
    ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx && \
    npm install -g @anthropic-ai/claude-code @google/gemini-cli && \
    npm cache clean --force

# What installing the projects' languages and dependencies needs (see
# Preparation in the API): mise, which installs the versions each project asks
# for in its own home, a compiler, and the libraries common gems and packages
# build against or load.
ARG MISE_VERSION=v2026.12.21
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
        build-essential pkg-config libpq-dev default-libmysqlclient-dev libsqlite3-dev libyaml-dev libffi-dev \
        libssl-dev zlib1g-dev libreadline-dev libgmp-dev libxml2-dev libxslt1-dev libvips42 unzip xz-utils && \
    curl -fsSL https://mise.run | MISE_VERSION=${MISE_VERSION} MISE_INSTALL_PATH=/usr/local/bin/mise MISE_INSTALL_HELP=0 sh && \
    mise --version && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives

# The servers of the projects' temporary databases (see SandboxDatabases), run
# inside the sandbox, never as services: no cluster or datadir of their own.
RUN mkdir -p /etc/postgresql-common/createcluster.d && \
    echo "create_main_cluster = false" > /etc/postgresql-common/createcluster.d/pulse.conf && \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y postgresql mariadb-server mariadb-client && \
    rm -rf /var/lib/mysql/* /var/lib/apt/lists /var/cache/apt/archives

# HOME is /var/lib/pulse as in the systemd unit: project clones go to
# /var/lib/pulse/dev/pulse (mount a volume there to keep them).
RUN groupadd --system --gid 1000 pulse && \
    useradd pulse --uid 1000 --gid 1000 --home-dir /var/lib/pulse --create-home --shell /bin/bash

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build --chown=pulse:pulse /app/api /app/api
COPY --from=web /web/build /app/web/build

USER pulse
ENV HOME=/var/lib/pulse \
    PULSE_CONFIG=/etc/pulse/config.toml \
    PULSE_LISTEN=0.0.0.0:8080
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s \
    CMD curl -fsS http://127.0.0.1:8080/healthz || exit 1

# bin/pulse runs db:migrate, then Puma.
CMD ["ruby", "bin/pulse"]
