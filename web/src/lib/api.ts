// Typed wrapper around the pulse REST API. Shapes mirror api/src/models.

export type ProjectStatus = "cloning" | "ready" | "failed";
export type TaskStatus =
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
  git_username: string | null;
  has_git_token: boolean;
  updated_at: string;
}

// Tokens are write-only: send one to replace it, or clear_* to remove it.
export interface SettingsInput {
  provider?: Provider;
  model?: string;
  token?: string;
  clear_token?: boolean;
  git_username?: string;
  git_token?: string;
  clear_git_token?: boolean;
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
  created_at: string;
  updated_at: string;
}

export interface Task {
  id: number;
  user_id: number;
  project_id: number;
  parent_task_id: number | null;
  status: TaskStatus;
  prompt: string;
  result: string | null;
  error: string | null;
  process_id: number | null;
  provider: Provider;
  model: string | null;
  commit_sha: string | null;
  created_at: string;
  started_at: string | null;
  finished_at: string | null;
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
  createProject: (p: { name: string; repo_url: string }) =>
    request<Project>("POST", "/projects", p),
  updateProject: (id: number, p: { name: string }) =>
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

  // status and exclude_status are comma-separated lists.
  tasks: (
    q: {
      project_id?: number;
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
    return request<Task[]>("GET", `/tasks?${params}`);
  },
  task: (id: number) => request<Task>("GET", `/tasks/${id}`),
  createTask: (t: {
    project_id: number;
    prompt: string;
    parent_task_id?: number;
  }) => request<Task>("POST", "/tasks", t),
  cancelTask: (id: number) => request<Task>("POST", `/tasks/${id}/cancel`),
  reviewTask: (id: number, status: "reviewed" | "rejected") =>
    request<Task>("POST", `/tasks/${id}/review`, { status }),
};
