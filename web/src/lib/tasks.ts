// Pulse task statuses, in board order.
import type { TaskStatus } from './api';

export const taskStatuses: { id: TaskStatus; label: string }[] = [
	{ id: 'todo', label: 'To do' },
	{ id: 'in_progress', label: 'In progress' },
	{ id: 'in_review', label: 'In review' },
	{ id: 'done', label: 'Done' }
];

export const taskStatusLabel = (s: string | null) => taskStatuses.find((x) => x.id === s)?.label ?? s ?? '';

// The prompt a run for the task starts with. Its first line is the commit
// message, so no "#id": on GitHub/GitLab that would link to an unrelated issue.
export const taskPrompt = (t: { title: string; description: string }) =>
	`${t.title}${t.description ? `\n\n${t.description}` : ''}`;
