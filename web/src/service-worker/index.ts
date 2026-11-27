// Makes the web app installable and lets the shell load offline. The API is
// never cached: runs and projects must always be fresh.
import { self as sw } from '$app/service-worker';
import { immutable, assets } from '$app/manifest';
import { version } from '$app/env';

const CACHE = `pulse-${version}`;
// Manifest paths are relative to the base path; `/` is the SPA fallback
// (index.html), used for every page.
const ASSETS = new Set(
	[...immutable, ...assets].map(({ path }) => new URL(path, sw.registration.scope).pathname)
);
ASSETS.add('/');

sw.addEventListener('install', (event) => {
	event.waitUntil(caches.open(CACHE).then((cache) => cache.addAll([...ASSETS])));
	sw.skipWaiting();
});

sw.addEventListener('activate', (event) => {
	event.waitUntil(
		caches
			.keys()
			.then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
			.then(() => sw.clients.claim())
	);
});

sw.addEventListener('fetch', (event) => {
	const req = event.request;
	const url = new URL(req.url);
	if (req.method !== 'GET' || url.origin !== sw.location.origin) return;
	if (url.pathname.startsWith('/api/') || url.pathname === '/healthz') return;

	// Pages: network first so a new deploy shows up, the cached shell offline.
	if (req.mode === 'navigate') {
		event.respondWith(fetch(req).catch(async () => (await caches.match('/')) ?? Response.error()));
		return;
	}

	// Build output and static files: from the cache (versioned per build).
	if (ASSETS.has(url.pathname)) {
		event.respondWith(caches.match(url.pathname).then((hit) => hit ?? fetch(req)));
	}
});
