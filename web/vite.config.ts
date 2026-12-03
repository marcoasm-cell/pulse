import adapter from '@sveltejs/adapter-static';
import { sveltekit } from '@sveltejs/kit/vite';
import { defineConfig } from 'vite';

export default defineConfig({
	plugins: [
		sveltekit({
			compilerOptions: {
				// Force runes mode for the project, except for libraries. Can be removed in svelte 6.
				runes: ({ filename }) =>
					filename.split(/[/\\]/).includes('node_modules') ? undefined : true
			},
			// Plain SPA: build/ is embedded into the API binary, which serves index.html
			// for every non-API path.
			adapter: adapter({ fallback: 'index.html' }),
			// Registered by the root layout, only in the browser: the desktop and
			// mobile apps bundle the files already.
			serviceWorker: { register: false }
		})
	],
	server: {
		// The API runs on :3003 in development.
		proxy: {
			// ws: the web terminal's WebSocket (/api/terminal/<ticket>).
			'/api': { target: 'http://localhost:3003', ws: true },
			'/healthz': 'http://localhost:3003'
		}
	}
});
