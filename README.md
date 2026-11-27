# pulse

A Ruby on Rails API that runs AI coding agents (Claude Code or Gemini CLI) against git
repositories. Users register projects (git repos), queue prompts as agent runs, and a
cron-driven dispatcher runs them one at a time per project: pull the latest
`dev`, run the prompt, commit as `feature: ...` and push.

Shipped as a `.deb`/`.rpm` that installs a systemd service, with its own Ruby.
The web app is served on the same port as the API.

## Repository

| Path | |
|---|---|
| `api/` | Rails 8.1 API (Ruby 4.0, PostgreSQL), packaging, Postman collection |
| `web/` | Web app (SvelteKit SPA), served by the API from `web/build` |
| `mobile/` | Mobile app (planned: Capacitor wrapping the web app) |
| `packages/` | Shared TS packages (planned: API client generated from OpenAPI) |
| `.github/workflows/` | `api.yml`, `web.yml` (path-filtered CI), `release.yml` (packages on `v*` tags) |

The root holds the pnpm workspace (`pnpm-workspace.yaml`, `pnpm-lock.yaml`) and a
`Makefile` that drives both apps.

## How it works

1. **Project created** → the API checks right away that the repo is reachable with the
   user's git credentials and has a `dev` or `main` branch (400 otherwise). The repo name
   from the URL is saved as `repo_name` and is the project's folder: `$HOME/dev/pulse/<repo-name>`
   of the user running pulse (`/var/lib/pulse/dev/pulse/<repo-name>` for the service, or `projects_dir` if set); a name
   already in use is a 409. It's then cloned in the background on `dev`. A repository
   without `dev` is cloned on `main`, and `dev` is created from it and pushed (so the
   user needs push access). Agents always work on `dev`. Status goes `cloning` → `ready`
   (or `failed`, retry with `POST /api/projects/{id}/clone`).
2. **Agent run created** → `queued`, with provider/model defaulting to the user's settings.
3. **Dispatcher** (cron, every 15s by default) claims the oldest queued run of every
   ready project that has nothing running. A unique index guarantees **one run in
   progress per project**; `max_parallel_runs` caps the total.
4. **Runner**: `git fetch` + hard reset to `origin/<branch>` → run the provider CLI in
   the project folder → if files changed, commit `feature: <first line of prompt>`
   and push (rebasing once if the branch moved). Output, error, commit SHA and the
   CLI's process id are stored on the run.
5. **Follow-up runs**: set `parent_run_id` to continue an earlier run. With Claude Code
   every run gets a `session_id` and the follow-up resumes that conversation
   (`--resume <id> --fork-session`, so one run can be continued more than once); the
   sessions live in the service user's `~/.claude`. When there is no session to resume
   (Gemini, or the session is gone), the prompts and outcomes of up to 5 earlier runs
   of the chain are prepended to the new prompt instead.
6. **Agent instructions** (`agent_instructions` in the config) go before every prompt:
   the run is non-interactive, and the agent must not commit, push or switch branches
   because Pulse does that. Set it to `""` to send prompts as they are.

**Tasks** come from two places:

- **Pulse tasks**, tracked in Pulse itself: a title, a Markdown description, a status
  (`todo` → `in_progress` → `in_review` → `done`) and an assignee (the project's owner or a
  member). Runs started from one carry its `task_id` and move it along: `in_progress` when
  a run is queued, `in_review` when one completes, `done` when a run is reviewed, back to
  `todo` when it's rejected. Only a task where the run left it is moved, so a status set by
  hand is kept.
- **Tracker tasks**: the work items assigned to the user in the trackers they connect in
  their settings (Jira, Trello, OpenProject, GitHub Issues, GitLab Issues, Linear), loaded
  live from each tracker, not stored.

The web app lists both together and can queue an agent run from either.

## API

All `/api` routes except auth need `Authorization: Bearer <token>`. Admins see every
project; other users only see the projects they own or are assigned to, and those
projects' agent runs. Only the owner or an admin can rename, re-clone or delete a project.

| Method | Path | |
|---|---|---|
| POST | `/api/auth/register` | `{email, name, password}` → `{token, user}` |
| POST | `/api/auth/login` | `{email, password}` → `{token, user}` |
| GET/PATCH | `/api/me` | profile; PATCH `{name?, current_password?, new_password?}` |
| GET/PUT | `/api/me/settings` | `{provider: "claude_code"\|"gemini", model?, token?, clear_token?}`; the token is never returned, only `has_token` |
| GET/POST | `/api/me/git_hosts` | connected git hosts, any number, one per host: `{id, source, base_url, host, account, has_token}`; tokens are never returned. POST `{source: "github"\|"gitlab"\|"gitea", base_url?, token}` checks the token against the host first (400 if it fails, 409 if the host is already connected); `base_url` is the instance for self-hosted ones (e.g. `https://git.company.com`, required for `gitea`), empty for github.com / gitlab.com |
| PATCH/DELETE | `/api/me/git_hosts/{id}` | PATCH `{base_url?, token?}` (an empty token keeps the saved one); DELETE disconnects it |
| GET | `/api/me/integrations` | connected trackers: `{source, base_url, username, account, has_token}`; tokens are never returned |
| PUT/DELETE | `/api/me/integrations/{source}` | connect/update or disconnect a tracker (`jira`, `trello`, `openproject`, `github`, `gitlab`, `linear`); PUT `{base_url?, username?, token?}` checks the credentials first (400 if they fail); `token` is required the first time |
| GET | `/api/me/integrations/{source}/projects` | the tracker's projects (Jira projects, Trello boards, OpenProject projects, GitHub/GitLab repositories, Linear teams) as `[{id, name}]`, loaded live, to link pulse projects to |
| GET | `/api/users`, `/api/users/{id}` | admins only: profiles (no password hash) |
| POST | `/api/users` | admins only: `{email, name, password, admin?}`; the first user to register is an admin |
| PATCH | `/api/users/{id}` | admins only: `{email?, name?, password?, admin?}`; admins can't remove their own admin flag |
| GET/POST | `/api/projects` | POST `{name, repo_url, task_tracker?, task_tracker_id?}` → 202, clones in background; 400 if the repo isn't reachable, 409 if its folder name is taken |
| PATCH | `/api/projects/{id}` | `{name?, task_tracker?, task_tracker_id?}`; `task_tracker` (`jira`, `trello`...) and `task_tracker_id` (an `id` from `/api/me/integrations/{source}/projects`) link it to a tracker project; `task_tracker: null` unlinks it |
| GET/DELETE | `/api/projects/{id}` | DELETE removes the clone and its agent runs (refused while one is in progress) |
| POST | `/api/projects/{id}/clone` | retry a failed clone |
| GET | `/api/projects/{id}/members` | users assigned to the project |
| PUT/DELETE | `/api/projects/{id}/members/{user_id}` | admins only: assign (`{permission?}`, default `developer`) or unassign a user |
| GET/POST | `/api/agent_runs` | GET `?project_id=&task_id=&status=&exclude_status=&limit=` (statuses comma-separated); POST `{project_id, prompt, parent_run_id?, task_id?, provider?, model?}`; `task_id` (a Pulse task of the same project) links the run to it |
| GET/PATCH/DELETE | `/api/agent_runs/{id}` | PATCH `{prompt?, model?}` while queued |
| POST | `/api/agent_runs/{id}/cancel` | cancels a queued run or kills a running one |
| POST | `/api/agent_runs/{id}/review` | `{status: "reviewed"\|"rejected"}` on a completed or failed run |
| GET | `/api/tasks` | `?source=` (comma-separated, `pulse` for Pulse's own) → `{tasks: [{source, id, key, title, status, project, project_id, url, updated_at, assignee?}], errors: [{source, error}]}`: the open Pulse tasks of the user's projects and the open tasks assigned to the user in their connected trackers, most recently updated first |
| GET/POST | `/api/projects/{id}/tasks` | the project's Pulse tasks (`?status=`, comma-separated), by status then most recently updated; POST `{title, description?, status?, assignee_id?}` |
| GET/PATCH/DELETE | `/api/tasks/{id}` | a Pulse task; PATCH `{title?, description?, status?, assignee_id?}` (anyone who sees the project); DELETE by its creator, the project's owner or an admin (its runs are kept) |
| GET | `/api/projects/{id}/assignees` | who its tasks can be assigned to: the owner and the members |
| GET | `/healthz` | DB check |

Git access: HTTPS URLs use the token of the git host the user connected for that URL's host
(`/api/me/git_hosts`: github.com, gitlab.com and any number of self-hosted GitHub Enterprise,
GitLab or Gitea/Forgejo servers), a PAT with push
access. A token is only ever sent to its own host; a repository on a host the user hasn't
connected is accessed without credentials. Cloning
uses the project owner's credentials, agent runs use those of the user who created the run. SSH URLs use the `pulse` user's SSH keys in
`/var/lib/pulse/.ssh`. Provider, git and tracker tokens are AES-256-GCM encrypted in the DB.

## API layout

```
api/
├── app/
│   ├── controllers/      # ApplicationController (errors → {"error": ...}), health,
│   │   └── api/          # auth, me, integrations, git hosts, projects, agent runs, tasks (Pulse's and
│   │                     # trackers'), project tasks; BaseController: JWT auth
│   ├── models/           # User (argon2 passwords), UserSettings (encrypted tokens), Project, AgentRun, Task,
│   │                     # Integration (tracker credentials), GitHost (git credentials per host)
│   └── services/
│       ├── git.rb            # clone / sync / commit / push via the git CLI
│       ├── project_cloner.rb # background clone, branch selection
│       ├── agent_runner.rb   # runs one agent run end to end
│       ├── trackers/         # Jira, Trello, OpenProject, GitHub, GitLab, Linear clients
│       ├── git_hosts/        # GitHub, GitLab, Gitea clients that check git tokens
│       └── dispatcher.rb     # cron dispatcher, not started automatically yet
├── lib/pulse/            # settings (/etc/pulse/config.toml), token cipher, web app middleware
├── bin/pulse             # production entry point: db:migrate, then Puma
├── db/migrate/           # applied by bin/pulse at startup
├── packaging/            # build script, systemd unit, default config, install scripts
├── postman/
└── test/
```

Puma runs as a single process (no workers): runs in progress are tracked in memory so
they can be cancelled, and the dispatcher must run once.

## Develop

Needs Ruby 4.0.9 (`api/.ruby-version`), Node 22 + pnpm, git and a PostgreSQL database.

```sh
make install                         # pnpm install + bundle install
cp api/packaging/config.toml dev.toml
# edit dev.toml: database_url (e.g. "postgres:///pulse_development"), projects_dir
# (relative to dev.toml; defaults to $HOME/dev/pulse),
# encryption_key (head -c 32 /dev/urandom | base64), jwt_secret (32+ chars)
make run        # creates/migrates the database, API on :8080
make dev-web    # web app on :5173, proxying /api to :8080
make test       # rubocop, brakeman, bundler-audit, Rails tests, then svelte-check
```

Tests use `api/test/pulse.toml` and the `pulse_test` database (override with
`PULSE_DATABASE_URL`). The API serves `web/build` if it exists (`make web`).

## Build the installer

Needs [ruby-build](https://github.com/rbenv/ruby-build) on the PATH, `gem install fpm`,
Ruby's build dependencies (libssl, libyaml, libffi, zlib headers) and `rpmbuild` for the rpm.

```sh
make package    # builds the web app, then dist/*.deb and dist/*.rpm (or: make deb / make rpm)
```

The package carries its own Ruby (built once into `dist/ruby-<version>`), the API with
its gems, and the web app, all under `/usr/lib/pulse`. Pushing a `v*` tag does the same
in CI and attaches both to a GitHub release. The package needs a glibc at least as new
as the build machine's, so build on the oldest distro you target (or in a matching container).

## Install on a server

```sh
sudo apt install ./pulse_0.2.0-1_amd64.deb     # or: sudo dnf install ./pulse-0.2.0-1.x86_64.rpm
curl localhost:8080/healthz
```

That's it. The package pulls in PostgreSQL, and the install step:

1. creates the `pulse` system user and its home `/var/lib/pulse` (where projects are cloned),
2. generates `encryption_key` and `jwt_secret` in `/etc/pulse/config.toml`,
3. runs `/usr/lib/pulse/setup-db`, which (initialising and starting PostgreSQL on
   RHEL/Fedora if needed) creates the `pulse` role and database. The role uses
   peer auth over the local socket, so there is no database password,
4. starts the service, which creates the tables on first start (`bin/pulse` runs the
   migrations before starting Puma). A database created by the earlier Rust version is
   kept as it is; passwords, stored tokens and login tokens stay valid.

To use a different PostgreSQL server, set `database_url` in the config and
`sudo systemctl restart pulse`; `setup-db` then leaves the local server alone.
Uninstalling keeps the database (drop it with `sudo -u postgres dropdb pulse`).

Logs: `journalctl -u pulse -f`

Install the provider CLIs system-wide so the `pulse` service user can run them
(e.g. `sudo npm install -g @anthropic-ai/claude-code @google/gemini-cli`). Each user
saves their own API/OAuth token via `PUT /api/me/settings`, and connects their git hosts
in Settings (`POST /api/me/git_hosts`).
