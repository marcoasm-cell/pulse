// The kinds of git host users connect for HTTPS repositories, and what each
// one asks for. Any number can be connected, several for the same host too;
// each project picks the one it uses.
import type { GitHostSource } from './api';
import type { Service } from './trackers';

export interface GitHostService extends Service {
	source: GitHostSource;
}

export const gitHosts: GitHostService[] = [
	{
		source: 'github',
		name: 'GitHub',
		baseUrl: {
			label: 'Instance URL',
			placeholder: 'https://github.com',
			required: false,
			hint: 'Empty for github.com; your server for GitHub Enterprise.'
		},
		token: {
			label: 'Personal access token',
			hint: 'Fine-grained with Contents: read and write on your repositories (and Administration: read and write on all of them to create new ones from Pulse), or classic with repo.'
		}
	},
	{
		source: 'gitlab',
		name: 'GitLab',
		baseUrl: {
			label: 'Instance URL',
			placeholder: 'https://gitlab.com',
			required: false,
			hint: 'Empty for gitlab.com; your server for self-hosted GitLab, e.g. https://git.company.com.'
		},
		token: {
			label: 'Personal access token',
			hint: 'With the read_user and write_repository scopes, or api to also create new repositories from Pulse.'
		}
	},
	{
		source: 'gitea',
		name: 'Gitea / Forgejo',
		baseUrl: {
			label: 'Instance URL',
			placeholder: 'https://git.company.com',
			required: true,
			hint: 'Your Gitea or Forgejo server, or https://codeberg.org.'
		},
		token: {
			label: 'Access token',
			hint: 'Settings → Applications → Generate token, with read:user and write:repository (which also lets Pulse create new repositories).'
		}
	}
];

export const gitHostService = (source: GitHostSource) =>
	gitHosts.find((g) => g.source === source) ?? gitHosts[0];

// `host[:port]` of an https:// repository URL, as GitHost.host has it; null for
// SSH and anything else.
export function repoHost(url: string): string | null {
	try {
		const u = new URL(url.trim());
		return u.protocol === 'https:' && u.hostname ? u.host.toLowerCase() : null;
	} catch {
		return null;
	}
}
