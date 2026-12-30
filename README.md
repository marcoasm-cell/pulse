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
| `desktop/` | Desktop app (Tauri wrapping the web app; Windows, macOS, Linux) |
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
   the project folder → if files changed, commit `feature: <first line of prompt>`,
   check the changes (see *Held runs*) and push (rebasing once if the branch moved). Output, error, commit SHA and the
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

**Preparation**: what a project needs so its tests can run, from its page (its owner and the
admins). Pulse reads the repository (Ruby, Node and Python, in any folder up to 2 deep) and
proposes the commands, to change as needed, for three steps:

1. *languages*: [mise](https://mise.jdx.dev) installs the versions the project asks for
   (`.ruby-version`, `.nvmrc`, `.tool-versions`...);
2. *dependencies*: `bundle install`, `npm ci`, a virtualenv...;
3. *tests*, with the temporary databases found in its dependencies. Once they pass they become
   its `verify_command`.

They run in the sandbox as a run of kind `prepare`, stopping at the first that fails, and
what they install stays in the project's home and in ignored folders of its clone. Runs install
again by themselves when the version files or lockfiles change; when an agent's changes can't
be installed they're held. The server needs mise and a compiler: the Docker image has both; with
the packages, install `mise` in `/usr/local/bin` or `/usr/bin`, and `build-essential`.

**Held runs**: an agent run's changes aren't pushed when they look wrong. The run is `held`,
with the reasons in `held_reasons`, when:

- it was stopped by a limit (`run_timeout_minutes`, or Claude Code's `max_turns` and
  `max_budget_usd`), after changing something;
- it changes more than `max_files` files or deletes more than `max_deletions`;
- it touches `protected_paths` (CI workflows, `deploy.sh`, Dockerfiles, compose files, `.env*`);
- it adds what looks like a password or key;
- the project's `verify_command` (Edit → Check before pushing) fails on them.

The limits are in `[runs]` in the config. The changes wait in the branch `pulse/run-<id>` of
Pulse's clone, never pushed (they may have a secret, or a workflow that would run). Approving
(review as `reviewed`) puts them on top of the latest `dev`; discarding (`rejected`) drops them.
A follow-up run starts with them in the project folder, and takes the held run's place once it
finishes with changes; those are checked as a whole again.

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

**Chats** let a user talk to the agent about a project without a run: each message is sent
to their provider's CLI right away (no queue, no sync, no commit), in the sandbox with the
clone mounted read-only, and the reply is kept with the conversation. Claude Code resumes
the chat's conversation on each message; with Gemini, or when that session is gone, the
earlier messages are sent as text. Chats are private to their user and kept until deleted.
**Run** in a chat queues an agent run that carries out what was discussed: it resumes the
chat's conversation (or gets its messages as text), with everything runs have (queue, checks,
held runs, commit and push). The chat waits for it, shows it, and goes on from its
conversation; when it fails or is cancelled, from where it was. Others in the project see the
run's prompt and output, not the chat: only its user can edit it while queued or resume its
conversation (`private_session`); a follow-up by someone else gets the earlier runs as text.
A **general** chat is about no project: the agent runs in an empty, read-only folder of the
user's (`<sandbox homes_dir>/chats-user-<id>-workspace`).

## API

All `/api` routes except auth need `Authorization: Bearer <token>`.

Everything belongs to an **organization**: its users, projects (and their runs, tasks and
live apps), and each user's git hosts, tracker connections and chats in it, so the tokens
used depend on the organization. Users can be in several, as `admin` or `member`, and work
in one at a time: the one their token is for (their first one by default; switch with
`POST /api/organizations/{id}/switch`). `admin` in the user JSON is the role in the
current organization. Its admins see every project in it and manage its users; other
users only see the projects they own or are assigned to, and those projects' agent runs.
Only the owner or an admin can rename, re-clone or delete a project. `superadmin` (the
first user to register; existing admins when upgrading) are the server's admins: the only
ones who open terminals and live apps without the sandbox.

The desktop and mobile apps call the API from their own origin (`tauri://localhost`,
`http(s)://tauri.localhost`, `capacitor://localhost`, `http(s)://localhost`), which CORS
always allows; add any other web origin to `cors_origins` in the config. No cookies are
involved, so no credentials are allowed.

| Method | Path | |
|---|---|---|
| POST | `/api/auth/register` | `{email, name, password, organization?}` → `{token, user}`; the user starts as the admin of a new organization (named `organization`, their name without it) |
| POST | `/api/auth/login` | `{email, password}` → `{token, user}` |
| GET/PATCH | `/api/me` | profile, with `organization` (the current one, `{id, name, role}`) and `organizations` (all of theirs); PATCH `{name?, current_password?, new_password?}` |
| GET/POST | `/api/organizations` | the user's organizations, `[{id, name, role}]`; POST `{name}` creates one, with the user as its admin |
| PATCH | `/api/organizations/{id}` | its admins only: `{name}` |
| POST | `/api/organizations/{id}/switch` | → `{token, user}`: a token for working in that organization |
| GET/PUT | `/api/me/settings` | `{provider: "claude_code"\|"gemini", model?, token?, clear_token?}`; the token is never returned, only `has_token` |
| GET/POST | `/api/me/git_hosts` | connected git hosts, any number, several for the same host too (e.g. two accounts): `{id, name, source, base_url, host, account, has_token}`; tokens are never returned. POST `{source: "github"\|"gitlab"\|"gitea", name?, base_url?, token}` (`name` is what it's shown as, unique per user; the token's account without one) checks the token against the host first (400 if it fails); `base_url` is the instance for self-hosted ones (e.g. `https://git.company.com`, required for `gitea`), empty for github.com / gitlab.com |
| PATCH/DELETE | `/api/me/git_hosts/{id}` | PATCH `{name?, base_url?, token?}` (an empty token keeps the saved one; `base_url` can't move it to another host while projects use it); DELETE disconnects it (409 while projects use it) |
| GET | `/api/me/integrations` | connected trackers: `{source, base_url, username, account, has_token}`; tokens are never returned |
| PUT/DELETE | `/api/me/integrations/{source}` | connect/update or disconnect a tracker (`jira`, `trello`, `openproject`, `github`, `gitlab`, `linear`); PUT `{base_url?, username?, token?}` checks the credentials first (400 if they fail); `token` is required the first time |
| GET | `/api/me/integrations/{source}/projects` | the tracker's projects (Jira projects, Trello boards, OpenProject projects, GitHub/GitLab repositories, Linear teams) as `[{id, name}]`, loaded live, to link pulse projects to |
| GET | `/api/users`, `/api/users/{id}` | admins only: the organization's users (no password hash), `admin` being their role in it |
| POST | `/api/users` | admins only: `{email, name?, password?, admin?}` adds a user to the organization: an existing account by its email (409 if already in it), otherwise a new one (`name` and `password` required) |
| PATCH | `/api/users/{id}` | admins only: `{email?, name?, password?, admin?}`; admins can't remove their own admin flag; `email`, `name` and `password` only for users who aren't in organizations the admin doesn't manage (403) |
| DELETE | `/api/users/{id}` | admins only: removes the user from the organization and its projects; the account is kept |
| GET/POST | `/api/projects` | POST `{name, repo_url, git_host_id?, task_tracker?, task_tracker_id?}` → 202, clones in background; `git_host_id` is the git host whose token it uses (omitted: the only one connected for the repo's host, 400 if there are several; `null`: none); 400 if the repo isn't reachable, 409 if its folder name is taken |
| GET/POST | `/api/projects/{id}/preparation` | `{languages_command, dependencies_command, test_command, databases, proposal, prepared, run}`: `proposal` is what the repository's files suggest, with `notes`; `run` the last preparation, with its `steps`. POST the first four → 201: saves them and queues a run of kind `prepare` (owner or admin; 409 while one is pending) |
| PATCH | `/api/projects/{id}` | `{name?, git_host_id?, commands?, verify_command?, databases?, live_setup?, live_start?, live_public?, task_tracker?, task_tracker_id?}`; `commands` replaces the project's commands, `[{name, command}]` (at most 20; names 1-40 letters, digits, spaces or `_.:-`, unique); `verify_command` is run on an agent's changes before they're pushed; `databases` its temporary databases, `["postgres", "mysql"]` or either, the first being `DATABASE_URL` (needs the sandbox); `live_setup` and `live_start` how its live app starts and `live_public` whether anyone with its address gets in (see Live apps); `git_host_id` switches the git host it uses (one of the owner's on the repo's host, checked against the repo; `null` for none); `task_tracker` (`jira`, `trello`...) and `task_tracker_id` (an `id` from `/api/me/integrations/{source}/projects`) link it to a tracker project; `task_tracker: null` unlinks it |
| GET/DELETE | `/api/projects/{id}` | DELETE removes the clone and its agent runs (refused while one is in progress) |
| POST | `/api/projects/{id}/commands/{name}/run` | anyone who sees the project queues one of its commands → 201 with a run of `kind: "command"` (`command_name`, its command line in `prompt`, no provider). It runs like an agent run (one at a time per project, on the latest `dev`, in the sandbox) but with no token, its output and errors together in `result`, and everything it changed thrown away (ignored files are kept); it isn't reviewed, edited or continued |
| POST | `/api/projects/{id}/terminal` | opens a web terminal → 201 `{run, ticket}`: a run of `kind: "terminal"` that holds the project's run slot while open (409 if a run has it). Connect a WebSocket to `/api/terminal/{ticket}` within 30 seconds (one use; the ticket is the authentication). Text frames in: `{"t":"i","d":input}`, `{"t":"r","c":cols,"r":rows}`; binary frames out with the shell's output, then `{"t":"exit","status","error"}`. A login shell on the latest `dev` in the sandbox, without tokens; ends when the shell exits, the socket closes, the run is cancelled, after 15 minutes without input or `run_timeout_minutes`, and everything it changed is thrown away (ignored files kept). Anyone who sees the project while the sandbox is on; only superadmins without it. Behind nginx, `/api/terminal/` needs the WebSocket upgrade headers (see `docker/nginx.conf`) |
| GET/POST/DELETE | `/api/projects/{id}/live` | the project's live app (see Live apps): `{status: "starting"\|"running"\|"stopped"\|"failed", url, enabled, configured, port, commit_sha, error, log, started_at, stopped_at, user_id}`; `enabled` is whether live apps are on, `configured` whether the project has a `live_start`; `log` its output (setup, start, the app's). POST → 202 starts it on the latest `dev`, or restarts it (409 when it's off, not configured, the project isn't cloned or `max_apps` are running); DELETE stops it. Anyone who sees the project while the sandbox is on; only superadmins without it |
| POST | `/api/projects/{id}/live/open` | `{url}`: a link to the running app that signs the browser in, one use, valid for a minute (409 when it isn't running) |
| POST | `/api/projects/{id}/promote` | `{to, from?}` promotes a branch → 201 with a run of `kind: "promote"` (`source_branch`, `target_branch`, no provider): `to` is `staging` (from `dev`) or `main` (from `staging`, the default, or `dev`). Queued and run like any other run (one at a time per project); it brings `to` up to `from` on the remote: creates it if missing, fast-forwards it when it can, and otherwise pushes a merge commit (authored like run commits). Conflicts or a `to` that moves meanwhile fail without pushing anything. `result` says what happened, with the commits promoted. Anyone who sees the project promotes to `staging`; only the owner or an admin to `main` |
| GET | `/api/projects/{id}/tree`, `/api/projects/{id}/file` | the repository, read-only, from git (never the working copy): `?path=&ref=`, `ref` a commit SHA (e.g. a run's) or empty for `dev` as last fetched. tree → `{sha, path, entries: [{name, path, type: "dir"\|"file"\|"symlink"\|"submodule", size}]}`; file → `{sha, path, type, size, binary, too_large, content}` (no content for binary files or over 1 MB; a symlink's is its target) |
| POST | `/api/projects/{id}/clone` | retry a failed clone |
| GET | `/api/projects/{id}/members` | users assigned to the project |
| PUT/DELETE | `/api/projects/{id}/members/{user_id}` | admins only: assign (`{permission?}`, default `developer`) or unassign a user |
| GET/POST | `/api/agent_runs` | GET `?project_id=&task_id=&status=&exclude_status=&limit=` (statuses comma-separated); POST `{project_id, prompt, parent_run_id?, task_id?, provider?, model?, images?}`; `task_id` (a Pulse task of the same project) links the run to it; `images` (`[{content_type, data}]`, base64 or a `data:` URL; PNG, JPEG, GIF or WebP, at most 10 of 10 MB) are given to the agent as files with the prompt |
| GET/PATCH/DELETE | `/api/agent_runs/{id}` | PATCH `{prompt?, model?}` while queued |
| GET | `/api/agent_runs/{id}/images/{position}` | an image attached to the run's prompt (`position` from 0, below `image_count`) |
| GET | `/api/agent_runs/{id}/diff` | what the run changed, read from its commit (nothing is stored): `{commit_sha, url, additions, deletions, files: [{path, old_path, status, additions, deletions, binary, too_large, patch}]}`; `url` is the commit on the repository's site when known; 404 without a commit |
| POST | `/api/agent_runs/{id}/cancel` | cancels a queued run or kills a running one |
| POST | `/api/agent_runs/{id}/review` | `{status: "reviewed"\|"rejected"}` on a completed, held or failed run; on a held one, `reviewed` pushes its changes to `dev` (409 on conflicts) and `rejected` drops them |
| GET | `/api/tasks` | `?source=` (comma-separated, `pulse` for Pulse's own) → `{tasks: [{source, id, key, title, status, project, project_id, url, updated_at, assignee?}], errors: [{source, error}]}`: the open Pulse tasks of the user's projects and the open tasks assigned to the user in their connected trackers, most recently updated first |
| GET/POST | `/api/projects/{id}/tasks` | the project's Pulse tasks (`?status=`, comma-separated), by status then most recently updated; POST `{title, description?, status?, assignee_id?}` |
| GET/PATCH/DELETE | `/api/tasks/{id}` | a Pulse task; PATCH `{title?, description?, status?, assignee_id?}` (anyone who sees the project); DELETE by its creator, the project's owner or an admin (its runs are kept) |
| GET | `/api/projects/{id}/assignees` | who its tasks can be assigned to: the owner and the members |
| GET/POST | `/api/chats` | chats with the agent about a project, outside of runs; each user sees only their own. GET `?project_id=&limit=` (`project_id=general` for the general chats) → `[{id, project_id, title, provider, model, session_id, replying, running, created_at, updated_at}]`, most recently active first; POST `{project_id?, message, provider?, model?, images?}` (no `project_id`: a general chat, `project_id: null`; `images` as for runs, given to the agent as files with the message) → 201 with the chat and its `messages: [{id, role: "user"\|"assistant", content, status: "pending"\|"completed"\|"failed"\|"cancelled", error, image_count, created_at, finished_at, run}]` (409 if the project isn't cloned). The reply is written in the background (`pending` until then, with what's written so far in `content`): the provider's CLI in the sandbox with the clone read-only, as it is (no sync, no commit, no run slot), with chat instructions instead of `agent_instructions`. Claude Code resumes the chat's conversation; otherwise the earlier messages are sent as text |
| GET/PATCH/DELETE | `/api/chats/{id}` | the chat with its messages; PATCH `{title}`; DELETE (409 while replying) |
| POST | `/api/chats/{id}/messages` | `{message, images?}` → 201 with the chat; 409 while the agent is still replying |
| GET | `/api/chats/{id}/messages/{message_id}/images/{position}` | an image attached to a message (`position` from 0, below `image_count`) |
| POST | `/api/chats/{id}/run` | `{instructions?, project_id?, images?}` → 201 with the chat (`running: true` until the run is over): queues a run that carries out what was discussed, `instructions` being its prompt. Its message in the chat has it in `run`, and its output in `content` once it finishes. A general chat needs `project_id`, and is about that project from then on. 409 while the agent is replying or another of its runs isn't over (as are new messages and deleting the chat) |
| POST | `/api/chats/{id}/cancel` | stops the reply being written |
| GET | `/healthz` | DB check: `{service: "pulse", status: "ok"\|"db_unavailable", version}`; the apps use it to check a server address |

Git access: an HTTPS project is linked to one of its owner's git hosts (`git_host_id`;
`/api/me/git_hosts`: github.com, gitlab.com and any number of self-hosted GitHub Enterprise,
GitLab or Gitea/Forgejo servers, several per host if needed), a PAT with push access, and
every clone, pull and push uses that token, whoever started the run. It must be on the
repository's host, so a token is only ever sent to its own host; a project without one is
accessed without credentials. Credential helpers (`~/.git-credentials`, keychains) are turned
off for these git commands. SSH URLs use the `pulse` user's SSH keys in
`/var/lib/pulse/.ssh`. Provider, git and tracker tokens are AES-256-GCM encrypted in the DB.

Sandbox: the agent CLIs run isolated with [bubblewrap](https://github.com/containers/bubblewrap)
(`[sandbox]` in the config, on by default). Inside, the CLI sees the project's clone at
`/workspace` (its `.git` read-only), the project's own home at `/home/agent` (kept between
runs for CLI sessions and caches, under `sandbox/<project id>` next to `projects_dir`), the
read-only system and the network, and only the run's provider token in its environment.
It doesn't see the Pulse config (encryption key, JWT secret), Pulse's environment (database
URL), the service user's home (SSH keys, other projects) or other processes. Pulse's own git
commands run with hooks and fsmonitor off, so nothing the agent leaves in the clone runs
outside the sandbox. When the sandbox can't start, runs fail rather than run without it:
check with `bin/rails pulse:sandbox_check` (the dispatcher also logs it at start). bubblewrap
needs unprivileged user namespaces: in Docker that means relaxing the container's seccomp,
AppArmor and /proc masking (`security_opt: seccomp=unconfined, apparmor=unconfined,
systempaths=unconfined`), and on Ubuntu 24.04 hosts possibly
`kernel.apparmor_restrict_unprivileged_userns=0`. Set `enabled = false` only where every
user is trusted (e.g. development).

Temporary databases: a project can have PostgreSQL and/or MySQL (`databases`, Edit → Temporary
databases). Every agent run, command, terminal and live app then gets its own, started inside
its sandbox by [`api/lib/sandbox/databases.sh`](api/lib/sandbox/databases.sh): empty, in the
sandbox's `/tmp`, listening on 127.0.0.1 on a free port with a random password, and gone when
the sandbox ends. The command finds them in its environment: `DATABASE_URL` (the first one),
`POSTGRES_URL` with libpq's `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`, and
`MYSQL_URL` with the MySQL client's `MYSQL_HOST`, `MYSQL_TCP_PORT`, `MYSQL_PWD`. The user is
`app`, owner of the `app` database, and can create others (e.g. a test database). Agents are
told about them in the prompt. PostgreSQL takes a second or two to start, MySQL a few more.
The servers come from the system: PostgreSQL (the `.deb` depends on it, as Pulse's own
database) and MariaDB or MySQL (`mariadb-server`, suggested; neither needs its service
running). The Docker image has both. They need the sandbox: without it they aren't started.

Live apps: a project's `dev` running on the server, at `https://<project>.<[live] domain>`
(the repository name as a DNS label), for the people who see the project. Set its
`live_setup` (dependencies, migrations, seeds) and `live_start` (must listen on `$PORT`, on
127.0.0.1 or ::1, and keep running) in Edit → Live app, then Start it from the project's
page. It runs from its own checkout of `dev` (under `[live] dir`), so agents keep working in
the clone, in the sandbox with the project's temporary databases (empty at every start: let
the setup migrate and seed them). Restart picks up the latest `dev`. It stops when asked,
when it exits, after `idle_minutes` without requests or open connections, and when Pulse
stops; at most `max_apps` run at once. Pulse proxies the app's host to it (WebSockets and
streaming included), so the app's code runs on another origin than Pulse and never sees
Pulse's session. To get in, Open asks Pulse for a one-use link that sets an HTTP-only cookie
on the app's host (12 hours, checked against the project's members on every request) and
that cookie is never passed on to the app. A project's app can be public instead (Edit → Live
app): anyone with the address gets in, without an account, it isn't stopped for being idle, and
it starts again after Pulse restarts. The app gets `PULSE_LIVE_URL` and
`PULSE_LIVE_HOST` in its environment, for frameworks that only answer known hosts (Rails'
`config.hosts`, Vite's `server.allowedHosts`), and the original `Host`, plus
`X-Forwarded-Host` and `X-Forwarded-Proto`, on every request. Set `[live] domain` and
route its wildcard to Pulse with its `Host` kept: see
[`docker/nginx-live.conf`](docker/nginx-live.conf) (wildcard DNS record and certificate).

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

## Desktop app

`desktop/` is a [Tauri 2](https://tauri.app) app: the web app from `web/build` in a native
window (WebView2 on Windows). Pulse still runs on a server; at sign-in the app asks for the
server's address (`pulse.company.com`, `192.168.1.50:8080`; without a scheme, IP addresses,
`localhost` and LAN names get `http://`, others `https://`), checks it with `/healthz` and
sends every request there. Links to other sites open in the system browser.

Needs Rust and, on Linux, the WebKitGTK headers (see Tauri's prerequisites).

```sh
cd desktop && npm install
npm run dev     # the web app's dev server in a window (CORS allows it in development)
npm run build   # installers in src-tauri/target/release/bundle (NSIS .exe and .msi on Windows)
```

Windows installers are built on Windows (or a `windows-latest` CI runner), not from WSL.

### Releases and automatic updates

The app checks the latest GitHub release when it starts and every 6 hours; when there is a
newer version it offers to install it and restart. Changes to `web/` only reach installed
apps through a new desktop release:

```sh
cd desktop && npm version 0.3.0      # updates package.json and package-lock.json
git commit -am "Desktop 0.3.0" && git tag desktop-v0.3.0 && git push origin HEAD desktop-v0.3.0
```

The tag runs `.github/workflows/desktop.yml`, which builds the Windows, macOS and Linux
installers into a draft release and publishes it once all of them succeed.

- Updates are signed. The repository secret `TAURI_SIGNING_PRIVATE_KEY` holds the private key
  (and `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` its password, if it has one); the public key is in
  `tauri.conf.json`. Keep a backup: if the private key is lost, installed apps can't be updated.
- Releases must be downloadable without signing in, so the repository has to be public. With a
  private one, publish the releases somewhere public and change `endpoints` in `tauri.conf.json`.
- The apps aren't signed with an Apple or Windows certificate, so the system warns on the first
  install.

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
