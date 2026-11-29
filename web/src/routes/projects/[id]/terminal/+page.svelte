<!-- A shell on the project, in its sandbox: see TerminalSession in the API. -->
<script lang="ts">
	import '@xterm/xterm/css/xterm.css';
	import { FitAddon } from '@xterm/addon-fit';
	import { Terminal } from '@xterm/xterm';
	import { page } from '$app/state';
	import { api, type Project } from '#lib/api.ts';
	import { message } from '#lib/format.ts';

	const id = $derived(Number(page.params.id));

	let project = $state<Project | null>(null);
	let screen = $state<HTMLDivElement>();
	let status = $state<'connecting' | 'open' | 'closed'>('connecting');
	let ended = $state('');
	let error = $state('');
	// Bumped to open a new terminal after one closed.
	let attempt = $state(0);

	$effect(() => {
		api.project(id).then(
			(p) => (project = p),
			(err) => (error = message(err))
		);
	});

	$effect(() => {
		const el = screen;
		const projectId = id;
		void attempt;
		if (!el) return;

		const term = new Terminal({
			cursorBlink: true,
			fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace',
			fontSize: 13,
			theme: { background: '#111114', foreground: '#e4e4e7', cursor: '#e4e4e7' }
		});
		const fit = new FitAddon();
		term.loadAddon(fit);
		term.open(el);
		fit.fit();
		term.focus();

		let ws: WebSocket | null = null;
		let disposed = false;
		status = 'connecting';
		ended = '';
		error = '';

		const send = (msg: object) => ws?.readyState === WebSocket.OPEN && ws.send(JSON.stringify(msg));
		const resize = () => {
			fit.fit();
			send({ t: 'r', c: term.cols, r: term.rows });
		};
		const observer = new ResizeObserver(resize);
		observer.observe(el);
		const input = term.onData((d) => send({ t: 'i', d }));

		api.openTerminal(projectId).then(
			({ ticket }) => {
				if (disposed) return;
				const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
				ws = new WebSocket(`${scheme}://${location.host}/api/terminal/${ticket}`);
				ws.binaryType = 'arraybuffer';
				ws.onopen = () => {
					status = 'open';
					resize();
				};
				ws.onmessage = (e) => {
					if (typeof e.data !== 'string') return term.write(new Uint8Array(e.data));
					const msg = JSON.parse(e.data);
					if (msg.t === 'exit') ended = msg.error ?? (msg.status === 'cancelled' ? 'Cancelled.' : 'Session ended.');
				};
				ws.onclose = () => {
					status = 'closed';
					if (!ended) ended = 'Disconnected.';
					term.write('\r\n\x1b[2m[terminal closed]\x1b[0m\r\n');
				};
			},
			(err) => {
				status = 'closed';
				error = message(err);
			}
		);

		return () => {
			disposed = true;
			observer.disconnect();
			input.dispose();
			ws?.close();
			term.dispose();
		};
	});
</script>

<div class="page-head">
	<div>
		<a href="/projects/{id}">← {project?.name ?? 'Project'}</a>
		<h1>Terminal</h1>
		<p class="muted">
			A shell on the latest {project?.branch ?? 'dev'}, in the project's sandbox and without tokens. While it's open the
			project's runs wait; when it closes, whatever was changed is thrown away (ignored files are kept). It closes
			after 15 minutes without input.
		</p>
	</div>
	{#if status === 'closed'}
		<button class="primary" onclick={() => attempt++}>Open a new terminal</button>
	{/if}
</div>

{#if error}<p class="error">{error}</p>{/if}
{#if ended && !error}<p class="muted">{ended}</p>{/if}

<div class="screen" class:closed={status === 'closed'} bind:this={screen}></div>

<style>
	.screen {
		height: min(70vh, 40rem);
		min-height: 16rem;
		padding: 0.5rem;
		border-radius: 8px;
		background: #111114;
		overflow: hidden;
	}
	.screen.closed {
		opacity: 0.7;
	}
	p {
		margin: 0 0 0.75rem;
	}
</style>
