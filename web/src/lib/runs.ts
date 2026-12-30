import type { Project } from './api';

// What queuing an agent run on `project` does, for under its prompt.
export function runNote(project: Pick<Project, 'verify_command'> | null | undefined, agent = 'The agent'): string {
  const check = project?.verify_command ? `, runs the project's check (${project.verify_command})` : '';
  return `${agent} changes the code${check}, commits it and pushes it to dev. Risky changes${
    check ? ' or a failing check' : ''
  } are held for your approval instead.`;
}

// Why an agent run can't be queued on `project` yet; empty when it can.
export function runBlocked(project: Pick<Project, 'status'> | null | undefined): string {
  if (!project) return 'Pick a ready project.';
  if (project.status === 'cloning') return 'The project is still cloning: runs can be queued once it is ready.';
  if (project.status === 'failed') return "The project's clone failed: re-clone it before queuing runs.";
  return '';
}
