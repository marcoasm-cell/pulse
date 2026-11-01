// Small display helpers shared by the pages.

export function message(err: unknown): string {
	return err instanceof Error ? err.message : String(err);
}

export function firstLine(text: string): string {
	return text.split('\n')[0];
}

export function initials(name: string): string {
	return name
		.split(/\s+/)
		.filter(Boolean)
		.slice(0, 2)
		.map((w) => w[0].toUpperCase())
		.join('');
}

// "just now", "5m ago", "3h ago", "2d ago", then a date.
export function timeAgo(iso: string | null, now = Date.now()): string {
	if (!iso) return '';
	const s = Math.max(0, (now - new Date(iso).getTime()) / 1000);
	if (s < 45) return 'just now';
	if (s < 3600) return `${Math.round(s / 60)}m ago`;
	if (s < 86400) return `${Math.round(s / 3600)}h ago`;
	if (s < 7 * 86400) return `${Math.round(s / 86400)}d ago`;
	return new Date(iso).toLocaleDateString();
}

// Elapsed time between two timestamps (or until now), e.g. "42s", "3m 10s", "1h 5m".
export function duration(from: string | null, to: string | null, now = Date.now()): string {
	if (!from) return '';
	const s = Math.round(((to ? new Date(to).getTime() : now) - new Date(from).getTime()) / 1000);
	if (s < 60) return `${s}s`;
	if (s < 3600) return `${Math.floor(s / 60)}m ${s % 60}s`;
	return `${Math.floor(s / 3600)}h ${Math.floor((s % 3600) / 60)}m`;
}
