// The task trackers users can connect, and what each one asks for.
import type { TrackerSource } from './api';

export interface TrackerField {
	label: string;
	placeholder: string;
	required: boolean;
	hint?: string;
}

// A service users connect to (task tracker, git host) and its form fields.
export interface Service {
	name: string;
	// Absent when the service doesn't use it.
	baseUrl?: TrackerField;
	username?: TrackerField;
	token: { label: string; hint: string };
}

export interface Tracker extends Service {
	source: TrackerSource;
}

// What IntegrationCard shows of a saved connection; tokens are never returned.
export interface Connection {
	// Git hosts only: the name the user gave it.
	name?: string;
	base_url: string | null;
	username?: string | null;
	host?: string;
	account: string | null;
}

export interface ConnectionInput {
	name?: string;
	base_url?: string;
	username?: string;
	token?: string;
}

export const trackers: Tracker[] = [
	{
		source: 'jira',
		name: 'Jira',
		baseUrl: { label: 'Site URL', placeholder: 'https://your-site.atlassian.net', required: true },
		username: {
			label: 'Account email',
			placeholder: 'you@example.com',
			required: false,
			hint: 'Leave empty for Jira Data Center with a personal access token.'
		},
		token: { label: 'API token', hint: 'Create one at id.atlassian.com → Security → API tokens.' }
	},
	{
		source: 'trello',
		name: 'Trello',
		username: {
			label: 'API key',
			placeholder: 'Your Power-Up API key',
			required: true,
			hint: 'From trello.com/power-ups/admin → your Power-Up → API key.'
		},
		token: { label: 'Token', hint: 'Generated from the "Token" link next to the API key.' }
	},
	{
		source: 'openproject',
		name: 'OpenProject',
		baseUrl: { label: 'Instance URL', placeholder: 'https://your-org.openproject.com', required: true },
		token: { label: 'API key', hint: 'My account → Access tokens → API → Generate.' }
	},
	{
		source: 'github',
		name: 'GitHub Issues',
		baseUrl: {
			label: 'API URL',
			placeholder: 'https://api.github.com',
			required: false,
			hint: 'Only for GitHub Enterprise Server: https://<host>/api/v3.'
		},
		token: { label: 'Personal access token', hint: 'Fine-grained with Issues: read, or classic with repo.' }
	},
	{
		source: 'gitlab',
		name: 'GitLab Issues',
		baseUrl: {
			label: 'Instance URL',
			placeholder: 'https://gitlab.com',
			required: false,
			hint: 'Only for self-hosted GitLab.'
		},
		token: { label: 'Personal access token', hint: 'With the read_api scope.' }
	},
	{
		source: 'linear',
		name: 'Linear',
		token: { label: 'API key', hint: 'Settings → Account → Security & access → Personal API keys.' }
	}
];

export const trackerName = (source: TrackerSource | 'pulse') =>
	source === 'pulse' ? 'Pulse' : (trackers.find((t) => t.source === source)?.name ?? source);
