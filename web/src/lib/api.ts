// Typed wrapper around the pulse REST API. Shapes mirror api/src/models.

import { apiUrl } from "./backend";

export type ProjectStatus = "cloning" | "ready" | "failed";
export type RunStatus =
  | "queued"
  | "running"
  | "completed"
  // Finished, but its changes wait for someone to approve them (held_reasons).
  | "held"
  | "failed"
  | "cancelled"
  | "reviewed"
  | "rejected";
export type Provider = "claude_code" | "gemini";

// One of the user's organizations, with their role in it. Everything in Pulse
// (users, projects, git hosts, trackers, chats) belongs to one; the user works
// in one at a time, the one their token is for (see api.switchOrganization).
export interface Organization {
  id: number;
  name: string;
  role: "admin" | "member";
  // When its logo last changed; null without one (see api.organizationLogo).
  logo_updated_at: string | null;
}

export interface User {
  id: number;
  email: string;
  name: string;
  // An admin of the current organization: sees every project and manages its users.
  admin: boolean;
  // The server's admin: opens terminals and live apps without the sandbox.
  superadmin: boolean;
  created_at: string;
  updated_at: string;
  // Only for the logged-in user (api.me, login): the organization they work
  // in and every one they can switch to.
  organization?: Organization | null;
  organizations?: Organization[];
}

// Adding an email that already has an account just adds them to the
// organization: name and password are only needed for new accounts.
export interface UserInput {
  email: string;
  name: string;
  password?: string;
  admin: boolean;
}

export type Permission = "reader" | "developer" | "maintainer";

// A user assigned to a project; :id in the members routes is the user id.
export interface ProjectMember {
  project_id: number;
  user_id: number;
  permission: Permission;
  created_at: string;
  user: Pick<User, "id" | "name" | "email" | "admin">;
}

export interface Settings {
  provider: Provider;
  model: string | null;
  has_token: boolean;
  // The models suggested for each provider: the user's own list or the default one.
  models: Record<Provider, ModelInfo[]>;
  updated_at: string;
}

// A model to suggest for a provider (api.models).
export interface ModelInfo {
  id: string;
  name: string;
}

// Tokens are write-only: send one to replace it, or clear_* to remove it.
export interface SettingsInput {
  provider?: Provider;
  model?: string;
  token?: string;
  clear_token?: boolean;
  // Replaces the suggested models of these providers; null restores the default list.
  models?: Partial<Record<Provider, ModelInfo[] | null>>;
}

export interface Project {
  id: number;
  user_id: number;
  name: string;
  repo_url: string;
  repo_name: string;
  branch: string | null;
  status: ProjectStatus;
  error: string | null;
  // The tracker project its tasks come from (see TrackerProject); both or neither.
  task_tracker: TrackerSource | null;
  task_tracker_id: string | null;
  // The owner's git host whose token is used for the repository; null for
  // none (SSH URLs, public repositories).
  git_host_id: number | null;
  // What anyone on the project can run (tests, lint...), in the sandbox.
  commands: ProjectCommand[];
  // Temporary databases started in the sandbox of every run, terminal and live
  // app, empty each time; the first is DATABASE_URL.
  databases: DatabaseEngine[];
  // Run on an agent's changes before they're pushed; when it fails they're held.
  verify_command: string | null;
  // How its live app starts: live_setup (optional), then live_start, which
  // must listen on $PORT. No live app without live_start.
  live_setup: string | null;
  live_start: string | null;
  // Anyone with its address gets in, without a Pulse account.
  live_public: boolean;
  created_at: string;
  updated_at: string;
}

export type DatabaseEngine = "postgres" | "mysql";

export type LiveAppStatus = "starting" | "running" | "stopped" | "failed";

// A project's live app: its dev running on the server, at `url`.
export interface LiveApp {
  id: number | null;
  project_id: number;
  // Who started it last.
  user_id: number | null;
  slug: string;
  status: LiveAppStatus;
  // Whether live apps are on ([live] domain in the server's config).
  enabled: boolean;
  // Whether the project has a start command.
  configured: boolean;
  url: string | null;
  port: number | null;
  // The dev commit it runs.
  commit_sha: string | null;
  error: string | null;
  // Its output: setup, start, and what the app prints.
  log: string | null;
  started_at: string | null;
  stopped_at: string | null;
}

// A null task_tracker unlinks the project from its tracker project. git_host_id
// must be one of the owner's, on the repository's host; null for none.
export interface ProjectCommand {
  name: string;
  command: string;
}

export interface ProjectInput {
  name?: string;
  // Replaces the project's commands.
  commands?: ProjectCommand[];
  verify_command?: string | null;
  databases?: DatabaseEngine[];
  live_setup?: string | null;
  live_start?: string | null;
  live_public?: boolean;
  git_host_id?: number | null;
  task_tracker?: TrackerSource | null;
  task_tracker_id?: string | null;
}

// What an agent did (or will do) with a prompt on a project.
export interface AgentRun {
  id: number;
  user_id: number;
  project_id: number;
  parent_run_id: number | null;
  status: RunStatus;
  // An agent run sends the prompt to a provider; a command run runs one of the
  // project's commands (command_name), its command line in prompt; a promote
  // run merges source_branch into target_branch on the remote.
  kind: "agent" | "command" | "terminal" | "promote" | "prepare";
  command_name: string | null;
  source_branch: string | null;
  target_branch: string | null;
  prompt: string;
  result: string | null;
  error: string | null;
  process_id: number | null;
  // null for command runs.
  provider: Provider | null;
  model: string | null;
  commit_sha: string | null;
  // Why its changes were held instead of pushed to dev; empty otherwise.
  held_reasons: string[];
  // What a prepare run does, in order; empty for the others.
  steps: PreparationStep[];
  // The provider conversation; a follow-up run resumes it (Claude Code only).
  session_id: string | null;
  // The Pulse task it works on.
  task_id: number | null;
  // Images attached to the prompt; see api.runImage.
  image_count: number;
  created_at: string;
  started_at: string | null;
  finished_at: string | null;
}

export interface PreparationStep {
  name: "languages" | "dependencies" | "tests";
  command: string;
  // Still queued once the run is over: it was never reached.
  status: "queued" | "running" | "completed" | "failed" | "cancelled";
  output?: string;
  started_at?: string;
  finished_at?: string;
}

export interface PreparationCommands {
  languages_command: string | null;
  dependencies_command: string | null;
  test_command: string | null;
  databases: DatabaseEngine[];
}

// How a project is got ready for agents: the saved commands, or the proposed
// ones before the first time.
export interface Preparation extends PreparationCommands {
  // Read from the repository's files; null when it isn't cloned.
  proposal: (PreparationCommands & { notes: string[] }) | null;
  // Whether its languages and dependencies are installed.
  prepared: boolean;
  // The last preparation.
  run: AgentRun | null;
}

export type RunImageType = "image/png" | "image/jpeg" | "image/gif" | "image/webp";

export interface RunImageInput {
  content_type: RunImageType;
  data: string;
}

// What a run changed: its commit, read from the project's repository.
export interface RunDiff {
  commit_sha: string;
  // The commit on the repository's website, when known.
  url: string | null;
  additions: number;
  deletions: number;
  files: RunDiffFile[];
}

export interface RunDiffFile {
  path: string;
  // Where a renamed file was.
  old_path: string | null;
  status: "added" | "deleted" | "renamed" | "modified";
  additions: number;
  deletions: number;
  binary: boolean;
  // Its patch was left out for being too big.
  too_large: boolean;
  // The file's unified diff; null when binary or too_large.
  patch: string | null;
}

// A project's repository, read from git at a commit (see api.projectTree).
export type RepoEntryType = "dir" | "file" | "symlink" | "submodule";

export interface RepoEntry {
  name: string;
  path: string;
  type: RepoEntryType;
  // Bytes, for files only.
  size: number | null;
}

export interface RepoTree {
  // The commit it was read at.
  sha: string;
  path: string;
  entries: RepoEntry[];
}

export interface RepoFile {
  sha: string;
  path: string;
  type: "file" | "symlink";
  size: number;
  binary: boolean;
  too_large: boolean;
  // The text; null when binary or too_large. A symlink's is where it points.
  content: string | null;
}

export type TaskStatus = "todo" | "in_progress" | "in_review" | "done";

export type Person = Pick<User, "id" | "name" | "email">;

// A task tracked in Pulse itself. Runs started from it move its status along:
// in_progress when queued, in_review when one completes, done when reviewed.
export interface PulseTask {
  id: number;
  project_id: number;
  title: string;
  // Markdown.
  description: string;
  status: TaskStatus;
  assignee_id: number | null;
  creator_id: number | null;
  assignee: Person | null;
  created_at: string;
  updated_at: string;
}

// Only the keys present are changed; assignee_id null unassigns.
export interface PulseTaskInput {
  title?: string;
  description?: string;
  status?: TaskStatus;
  assignee_id?: number | null;
}

export type TrackerSource =
  | "jira"
  | "trello"
  | "openproject"
  | "github"
  | "gitlab"
  | "linear";

// A connection to a task tracker; the token is never returned.
export interface Integration {
  source: TrackerSource;
  base_url: string | null;
  username: string | null;
  account: string | null;
  has_token: boolean;
  updated_at: string;
}

// An empty base_url or username clears it; an empty token keeps the saved one.
export interface IntegrationInput {
  base_url?: string;
  username?: string;
  token?: string;
}

export type GitHostSource = "github" | "gitlab" | "gitea";

// HTTPS credentials for a git host, used by the projects linked to it (their
// repositories are on `host`); the token is never returned.
export interface GitHost {
  id: number;
  // What it's shown as, e.g. "Work GitLab"; unique per user.
  name: string;
  source: GitHostSource;
  base_url: string | null;
  host: string;
  account: string | null;
  has_token: boolean;
  updated_at: string;
}

// An empty base_url clears it (github.com / gitlab.com); an empty token keeps
// the saved one.
export interface GitHostInput {
  name?: string;
  base_url?: string;
  token?: string;
}

// A work item from a tracker (Jira issue, Trello card, OpenProject work package...)
// or a Pulse task (source "pulse": url is the app's /tasks/{id}, project_id the
// Pulse project's id, and it has an assignee).
export interface Task {
  source: TrackerSource | "pulse";
  id: string;
  key: string;
  title: string;
  status: string | null;
  project: string | null;
  // Matches Project.task_tracker_id of the pulse projects linked to it.
  project_id: string | null;
  url: string;
  updated_at: string | null;
  assignee?: Person | null;
}

// Where a tracker groups tasks: a Jira project, Trello board, OpenProject
// project, GitHub/GitLab repository or Linear team.
export interface TrackerProject {
  id: string;
  name: string;
}

export interface TasksResponse {
  tasks: Task[];
  // Trackers that couldn't be loaded.
  errors: { source: TrackerSource; error: string }[];
}

// A conversation with the agent about a project, outside of runs: it reads the
// project (read-only) and answers; nothing is committed. Only its user sees it.
// A general chat (project_id null) is about no project.
export interface Chat {
  id: number;
  user_id: number;
  project_id: number | null;
  title: string;
  provider: Provider;
  model: string | null;
  session_id: string | null;
  // Whether the agent is writing a reply.
  replying: boolean;
  // Whether a run started from it is queued or in progress; it waits for it.
  running: boolean;
  created_at: string;
  updated_at: string;
  // Only from api.chat and the calls that send a message.
  messages?: ChatMessage[];
}

export interface ChatMessage {
  id: number;
  chat_id: number;
  role: "user" | "assistant";
  // Markdown, from the agent.
  content: string;
  // An assistant message is pending while the agent writes it.
  status: "pending" | "completed" | "failed" | "cancelled";
  error: string | null;
  // Images attached to a user's message; see api.chatImage.
  image_count: number;
  created_at: string;
  finished_at: string | null;
  // The run started from the chat that this message shows; content is its
  // output once it finishes.
  run: AgentRun | null;
}

export interface AuthResponse {
  token: string;
  user: User;
}

export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
  ) {
    super(message);
  }
}

let token: string | null = null;
let onUnauthorized: () => void = () => {};

export function configure(opts: {
  token: string | null;
  onUnauthorized?: () => void;
}) {
  token = opts.token;
  if (opts.onUnauthorized) onUnauthorized = opts.onUnauthorized;
}

async function request<T>(
  method: string,
  path: string,
  body?: unknown,
): Promise<T> {
  const headers: Record<string, string> = {};
  if (body !== undefined) headers["Content-Type"] = "application/json";
  if (token) headers["Authorization"] = `Bearer ${token}`;

  const res = await fetch(apiUrl(`/api${path}`), {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (res.status === 401 && token) onUnauthorized();
  if (!res.ok) {
    const data = await res.json().catch(() => null);
    throw new ApiError(res.status, data?.error ?? res.statusText);
  }
  return res.status === 204 ? (undefined as T) : res.json();
}

export const api = {
  login: (email: string, password: string) =>
    request<AuthResponse>("POST", "/auth/login", { email, password }),
  // The user starts in an organization of their own (named after them without one).
  register: (email: string, name: string, password: string, organization?: string) =>
    request<AuthResponse>("POST", "/auth/register", { email, name, password, organization }),
  me: () => request<User>("GET", "/me"),
  updateMe: (u: {
    name?: string;
    current_password?: string;
    new_password?: string;
  }) => request<User>("PATCH", "/me", u),
  settings: () => request<Settings>("GET", "/me/settings"),
  updateSettings: (s: SettingsInput) =>
    request<Settings>("PUT", "/me/settings", s),
  // Listed by the provider's API with the user's token, or a fixed list.
  models: (provider: Provider) =>
    request<ModelInfo[]>("GET", `/me/models?provider=${provider}`),

  organizations: () => request<Organization[]>("GET", "/organizations"),
  // The user becomes its admin.
  createOrganization: (name: string) =>
    request<Organization>("POST", "/organizations", { name }),
  renameOrganization: (id: number, name: string) =>
    request<Organization>("PATCH", `/organizations/${id}`, { name }),
  // A new token, for working in that organization.
  switchOrganization: (id: number) =>
    request<AuthResponse>("POST", `/organizations/${id}/switch`),
  // Admins only. `data` is a data: URL (PNG, JPEG, GIF or WebP, up to 1 MB).
  setOrganizationLogo: (id: number, data: string) =>
    request<Organization>("PUT", `/organizations/${id}/logo`, { data }),
  removeOrganizationLogo: (id: number) =>
    request<Organization>("DELETE", `/organizations/${id}/logo`),
  // Its logo as a blob: URL to revoke when done with it.
  organizationLogo: async (id: number) => {
    const res = await fetch(apiUrl(`/api/organizations/${id}/logo`), {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (!res.ok) throw new ApiError(res.status, res.statusText);
    return URL.createObjectURL(await res.blob());
  },

  // The current organization's users (admins only).
  users: () => request<User[]>("GET", "/users"),
  user: (id: number) => request<User>("GET", `/users/${id}`),
  createUser: (u: UserInput) => request<User>("POST", "/users", u),
  updateUser: (id: number, u: Partial<UserInput>) =>
    request<User>("PATCH", `/users/${id}`, u),
  // Removes them from the current organization; their account is kept.
  removeUser: (id: number) => request<void>("DELETE", `/users/${id}`),

  projects: () => request<Project[]>("GET", "/projects"),
  project: (id: number) => request<Project>("GET", `/projects/${id}`),
  // Either repo_url, an existing repository, or create_repo with repo_name and
  // git_host_id: a new repository (with main and dev) in that host's account,
  // private unless `private` is false.
  createProject: (p: {
    name: string;
    repo_url?: string;
    create_repo?: boolean;
    repo_name?: string;
    private?: boolean;
    // Omitted: the only one connected for the repository's host, if any.
    git_host_id?: number | null;
    task_tracker?: TrackerSource;
    task_tracker_id?: string;
  }) =>
    request<Project>("POST", "/projects", p),
  updateProject: (id: number, p: ProjectInput) =>
    request<Project>("PATCH", `/projects/${id}`, p),
  deleteProject: (id: number) => request<void>("DELETE", `/projects/${id}`),
  // `ref` is a commit SHA; without it, the work branch as last fetched.
  projectTree: (id: number, path = "", ref?: string) =>
    request<RepoTree>("GET", `/projects/${id}/tree?${new URLSearchParams({ path, ...(ref && { ref }) })}`),
  projectFile: (id: number, path: string, ref?: string) =>
    request<RepoFile>("GET", `/projects/${id}/file?${new URLSearchParams({ path, ...(ref && { ref }) })}`),
  // Opens a web terminal: connect to /api/terminal/<ticket> within 30 seconds.
  openTerminal: (projectId: number) =>
    request<{ run: AgentRun; ticket: string }>("POST", `/projects/${projectId}/terminal`),
  runCommand: (projectId: number, name: string) =>
    request<AgentRun>("POST", `/projects/${projectId}/commands/${encodeURIComponent(name)}/run`),
  // Queues a promotion: dev → staging, staging (default) or dev → main.
  promote: (projectId: number, to: "staging" | "main", from?: "dev" | "staging") =>
    request<AgentRun>("POST", `/projects/${projectId}/promote`, { to, from }),
  preparation: (projectId: number) =>
    request<Preparation>("GET", `/projects/${projectId}/preparation`),
  // Saves the commands and queues a run of them; the tests become the project's
  // verify_command once they pass.
  prepare: (projectId: number, p: PreparationCommands) =>
    request<Preparation>("POST", `/projects/${projectId}/preparation`, p),
  liveApp: (projectId: number) => request<LiveApp>("GET", `/projects/${projectId}/live`),
  // Starts the live app, or restarts it on the latest dev.
  startLiveApp: (projectId: number) => request<LiveApp>("POST", `/projects/${projectId}/live`),
  stopLiveApp: (projectId: number) => request<LiveApp>("DELETE", `/projects/${projectId}/live`),
  // A one-use link, valid for a minute, that signs the browser into the app.
  openLiveApp: (projectId: number) =>
    request<{ url: string }>("POST", `/projects/${projectId}/live/open`),
  retryClone: (id: number) => request<Project>("POST", `/projects/${id}/clone`),
  members: (projectId: number) =>
    request<ProjectMember[]>("GET", `/projects/${projectId}/members`),
  addMember: (
    projectId: number,
    userId: number,
    permission: Permission = "developer",
  ) =>
    request<ProjectMember>("PUT", `/projects/${projectId}/members/${userId}`, {
      permission,
    }),
  removeMember: (projectId: number, userId: number) =>
    request<void>("DELETE", `/projects/${projectId}/members/${userId}`),
  // The owner and the members: who its tasks can be assigned to.
  assignees: (projectId: number) =>
    request<Person[]>("GET", `/projects/${projectId}/assignees`),

  // status is a comma-separated list.
  projectTasks: (projectId: number, status?: string) =>
    request<PulseTask[]>(
      "GET",
      `/projects/${projectId}/tasks${status ? `?${new URLSearchParams({ status })}` : ""}`,
    ),
  createTask: (projectId: number, t: PulseTaskInput & { title: string }) =>
    request<PulseTask>("POST", `/projects/${projectId}/tasks`, t),
  task: (id: number) => request<PulseTask>("GET", `/tasks/${id}`),
  updateTask: (id: number, t: PulseTaskInput) =>
    request<PulseTask>("PATCH", `/tasks/${id}`, t),
  deleteTask: (id: number) => request<void>("DELETE", `/tasks/${id}`),

  // status and exclude_status are comma-separated lists.
  runs: (
    q: {
      project_id?: number;
      task_id?: number;
      status?: string;
      exclude_status?: string;
      // Only queued or running runs and agent runs waiting for review.
      open?: boolean;
      limit?: number;
    } = {},
  ) => {
    const params = new URLSearchParams(
      Object.entries(q).flatMap(([k, v]) =>
        v === undefined ? [] : [[k, String(v)]],
      ),
    );
    return request<AgentRun[]>("GET", `/agent_runs?${params}`);
  },
  run: (id: number) => request<AgentRun>("GET", `/agent_runs/${id}`),
  createRun: (r: {
    project_id: number;
    prompt: string;
    parent_run_id?: number;
    task_id?: number;
    // Default to the parent's, then to the user's settings.
    provider?: Provider;
    model?: string;
    // Attached to the prompt, data base64 (or a data: URL).
    images?: RunImageInput[];
  }) => request<AgentRun>("POST", "/agent_runs", r),
  // Only while the run is queued; an empty model is the default one.
  updateRun: (id: number, r: { prompt?: string; model?: string | null }) =>
    request<AgentRun>("PATCH", `/agent_runs/${id}`, r),
  // An image attached to a run's prompt (position from 0), as a blob: URL to
  // revoke when done with it.
  runImage: async (id: number, position: number) => {
    const res = await fetch(apiUrl(`/api/agent_runs/${id}/images/${position}`), {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (!res.ok) throw new ApiError(res.status, res.statusText);
    return URL.createObjectURL(await res.blob());
  },
  runDiff: (id: number) => request<RunDiff>("GET", `/agent_runs/${id}/diff`),
  cancelRun: (id: number) =>
    request<AgentRun>("POST", `/agent_runs/${id}/cancel`),
  // On a held run, reviewed pushes its changes to dev and rejected drops them.
  reviewRun: (id: number, status: "reviewed" | "rejected") =>
    request<AgentRun>("POST", `/agent_runs/${id}/review`, { status }),

  chats: (projectId?: number) =>
    request<Chat[]>(
      "GET",
      `/chats${projectId ? `?${new URLSearchParams({ project_id: String(projectId) })}` : ""}`,
    ),
  chat: (id: number) => request<Chat>("GET", `/chats/${id}`),
  // Starts a chat with its first message; the reply is written in the background.
  // Without a project_id, a general chat.
  createChat: (c: { project_id: number | null; message: string; images?: RunImageInput[] }) =>
    request<Chat>("POST", "/chats", c),
  // The images are given to the agent with the message, as for runs.
  sendChatMessage: (id: number, message: string, images?: RunImageInput[]) =>
    request<Chat>("POST", `/chats/${id}/messages`, { message, images }),
  // Queues a run that carries out what was discussed. A general chat needs the
  // project, and is about it from then on.
  runChat: (id: number, r: { instructions: string; project_id?: number; images?: RunImageInput[] }) =>
    request<Chat>("POST", `/chats/${id}/run`, r),
  // An image attached to a chat message (position from 0), as a blob: URL to
  // revoke when done with it.
  chatImage: async (chatId: number, messageId: number, position: number) => {
    const res = await fetch(apiUrl(`/api/chats/${chatId}/messages/${messageId}/images/${position}`), {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (!res.ok) throw new ApiError(res.status, res.statusText);
    return URL.createObjectURL(await res.blob());
  },
  cancelChat: (id: number) => request<Chat>("POST", `/chats/${id}/cancel`),
  renameChat: (id: number, title: string) =>
    request<Chat>("PATCH", `/chats/${id}`, { title }),
  deleteChat: (id: number) => request<void>("DELETE", `/chats/${id}`),

  integrations: () => request<Integration[]>("GET", "/me/integrations"),
  // Checks the credentials before saving; the token is required the first time.
  connectIntegration: (source: TrackerSource, i: IntegrationInput) =>
    request<Integration>("PUT", `/me/integrations/${source}`, i),
  // Loaded live from the tracker.
  integrationProjects: (source: TrackerSource) =>
    request<TrackerProject[]>("GET", `/me/integrations/${source}/projects`),
  disconnectIntegration: (source: TrackerSource) =>
    request<void>("DELETE", `/me/integrations/${source}`),

  gitHosts: () => request<GitHost[]>("GET", "/me/git_hosts"),
  // Both check the token against the host before saving; 409 if the host is
  // already connected.
  connectGitHost: (source: GitHostSource, h: GitHostInput) =>
    request<GitHost>("POST", "/me/git_hosts", { source, ...h }),
  updateGitHost: (id: number, h: GitHostInput) =>
    request<GitHost>("PATCH", `/me/git_hosts/${id}`, h),
  disconnectGitHost: (id: number) =>
    request<void>("DELETE", `/me/git_hosts/${id}`),
  // Loaded live from the connected trackers; source is a comma-separated list.
  tasks: (source?: string) =>
    request<TasksResponse>(
      "GET",
      `/tasks${source ? `?${new URLSearchParams({ source })}` : ""}`,
    ),
};
