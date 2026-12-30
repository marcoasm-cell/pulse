// Which Pulse server the web app talks to. In the browser it's the site itself
// (Pulse serves the web app), so every URL stays relative. In the desktop and
// mobile apps the web app is bundled and served from the app's own origin, so the
// user picks a server at sign-in and every request goes to it.

const KEY = 'pulse.server';

type NativeWindow = Window & {
	__TAURI_INTERNALS__?: { invoke(cmd: string, args?: object): Promise<unknown> };
	Capacitor?: { isNativePlatform?(): boolean };
};

const native = (typeof window === 'undefined' ? {} : window) as NativeWindow;

export const isTauri = '__TAURI_INTERNALS__' in native;
// Inside the desktop or mobile app, not a browser.
export const isApp = isTauri || native.Capacitor?.isNativePlatform?.() === true;

function stored(): string {
	try {
		return localStorage.getItem(KEY) ?? '';
	} catch {
		return '';
	}
}

let base = isApp ? stored() : '';

// The server's base URL, e.g. `https://pulse.company.com` or `http://192.168.1.50:8080`;
// empty in the browser.
export function serverUrl(): string {
	return base;
}

export function setServerUrl(url: string) {
	base = url;
	try {
		localStorage.setItem(KEY, url);
	} catch {
		// Kept for this session only.
	}
}

// `path` starts with `/`, e.g. `/api/projects`.
export function apiUrl(path: string): string {
	return `${base}${path}`;
}

export function wsUrl(path: string): string {
	const url = new URL(apiUrl(path), location.href);
	url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
	return url.href;
}

// Hosts that are almost always plain http: this machine, IP addresses, and LAN
// names (no dot, or `.local`/`.lan`).
function isLocalHost(hostname: string): boolean {
	const h = hostname.toLowerCase();
	return (
		h === 'localhost' ||
		h.endsWith('.localhost') ||
		h.startsWith('[') ||
		/^\d{1,3}(\.\d{1,3}){3}$/.test(h) ||
		!h.includes('.') ||
		h.endsWith('.local') ||
		h.endsWith('.lan')
	);
}

// What the user typed → a base URL: `192.168.1.50:8080` → `http://192.168.1.50:8080`,
// `pulse.company.com/` → `https://pulse.company.com`, a pasted `…/api` or
// `…/healthz` dropped. The port and any path Pulse is served under are kept.
export function normalizeServerUrl(input: string): string {
	let text = input.trim();
	if (!text) throw new Error('Enter the server address.');
	if (!/^[a-z][a-z\d+.-]*:\/\//i.test(text)) {
		let hostname = '';
		try {
			hostname = new URL(`http://${text}`).hostname;
		} catch {
			throw new Error(`"${input.trim()}" isn't a valid address.`);
		}
		text = `${isLocalHost(hostname) ? 'http' : 'https'}://${text}`;
	}

	let url: URL;
	try {
		url = new URL(text);
	} catch {
		throw new Error(`"${input.trim()}" isn't a valid address.`);
	}
	if (url.protocol !== 'http:' && url.protocol !== 'https:') {
		throw new Error('The address must start with http:// or https://.');
	}

	const path = url.pathname.replace(/\/+$/, '').replace(/\/(api|healthz)$/, '');
	return `${url.origin}${path}`;
}

// Plain http to anything but this machine: the password and token travel unencrypted.
export function isUnencrypted(url: string): boolean {
	try {
		const { protocol, hostname } = new URL(url);
		return protocol === 'http:' && !['localhost', '127.0.0.1', '[::1]'].includes(hostname);
	} catch {
		return false;
	}
}

// Checks that `url` is a reachable Pulse server, with a readable error if not.
export async function checkServer(url: string): Promise<{ version: string }> {
	let res: Response;
	try {
		res = await fetch(`${url}/healthz`, { signal: AbortSignal.timeout(10_000) });
	} catch {
		throw new Error(
			`Can't reach a Pulse server at ${url}. Check the address and that the server is running and up to date.`
		);
	}
	const body = await res.json().catch(() => null);
	if (body?.service !== 'pulse') throw new Error(`${url} isn't a Pulse server.`);
	if (body.status !== 'ok') throw new Error(`The Pulse server at ${url} is up but its database isn't available.`);
	return { version: String(body.version ?? '') };
}

// Opens a link in the system browser from the desktop app, where the webview
// would otherwise ignore it (target="_blank") or navigate away from Pulse.
export function openExternal(url: string): boolean {
	if (!isTauri) return false;
	native.__TAURI_INTERNALS__!.invoke('plugin:opener|open_url', { url }).catch(() => {});
	return true;
}

// The version of a newer desktop app, or null if this one is up to date (always
// null outside the desktop app and in its development builds).
export async function checkForUpdate(): Promise<string | null> {
	if (!isTauri) return null;
	return (await native.__TAURI_INTERNALS__!.invoke('check_update')) as string | null;
}

// Downloads and installs the newer version, then restarts the app. Only returns
// (by throwing) if that failed.
export async function installUpdate(): Promise<void> {
	await native.__TAURI_INTERNALS__!.invoke('install_update');
}
