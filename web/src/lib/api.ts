// Typed wrapper around the pulse REST API. Shapes mirror api/src/models.

export type ProjectStatus = "cloning" | "ready" | "failed";
export type RunStatus =
  | "queued"
  | "running"
  | "completed"
  | "failed"
  | "cancelled"
  | "reviewed"
  | "rejected";
export type Provider = "claude_code" | "gemini";

export interface User {
  id: number;
  email: string;
  name: string;
  admin: boolean;
  created_at: string;
  updated_at: string;
}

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
  updated_at: string;
}

// Tokens are write-only: send one to replace it, or clear_* to remove it.
export interface SettingsInput {
  provider?: Provider;
  model?: string;
  token?: string;
  clear_token?: boolean;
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
  created_at: string;
  updated_at: string;
}

// A null task_tracker unlinks the project from its tracker project.
export interface ProjectInput {
  name?: string;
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
  prompt: string;
  result: string | null;
  error: string | null;
  process_id: number | null;
  provider: Provider;
  model: string | null;
  commit_sha: string | null;
  // The provider conversation; a follow-up run resumes it (Claude Code only).
  session_id: string | null;
  // The Pulse task it works on.
  task_id: number | null;
  created_at: string;
  started_at: string | null;
  finished_at: string | null;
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

// HTTPS credentials for a git host, used for the repositories on `host`
// (one connection per host); the token is never returned.
export interface GitHost {
  id: number;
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

  const res = await fetch(`/api${path}`, {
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
  register: (email: string, name: string, password: string) =>
    request<AuthResponse>("POST", "/auth/register", { email, name, password }),
  me: () => request<User>("GET", "/me"),
  updateMe: (u: {
    name?: string;
    current_password?: string;
    new_password?: string;
  }) => request<User>("PATCH", "/me", u),
  settings: () => request<Settings>("GET", "/me/settings"),
  updateSettings: (s: SettingsInput) =>
    request<Settings>("PUT", "/me/settings", s),

  users: () => request<User[]>("GET", "/users"),
  user: (id: number) => request<User>("GET", `/users/${id}`),
  createUser: (u: UserInput) => request<User>("POST", "/users", u),
  updateUser: (id: number, u: Partial<UserInput>) =>
    request<User>("PATCH", `/users/${id}`, u),

  projects: () => request<Project[]>("GET", "/projects"),
  project: (id: number) => request<Project>("GET", `/projects/${id}`),
  createProject: (p: {
    name: string;
    repo_url: string;
    task_tracker?: TrackerSource;
    task_tracker_id?: string;
  }) =>
    request<Project>("POST", "/projects", p),
  updateProject: (id: number, p: ProjectInput) =>
    request<Project>("PATCH", `/projects/${id}`, p),
  deleteProject: (id: number) => request<void>("DELETE", `/projects/${id}`),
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
  }) => request<AgentRun>("POST", "/agent_runs", r),
  cancelRun: (id: number) =>
    request<AgentRun>("POST", `/agent_runs/${id}/cancel`),
  reviewRun: (id: number, status: "reviewed" | "rejected") =>
    request<AgentRun>("POST", `/agent_runs/${id}/review`, { status }),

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
