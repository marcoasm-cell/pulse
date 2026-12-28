<!-- A project's live app: its dev running on the server, with start, stop, open and its output. -->
<script lang="ts">
	import { api, type LiveApp, type Project } from './api';
	import { message } from './format';
	import Icon from './Icon.svelte';
	import StatusBadge from './StatusBadge.svelte';

	let { project, manages }: { project: Project; manages: boolean } = $props();

	let app = $state<LiveApp | null>(null);
	let busy = $state(false);
	let error = $state('');
	let showLog = $state(false);
	const active = $derived(app?.status === 'starting' || app?.status === 'running');

	async function load() {
		try {
			app = await api.liveApp(project.id);
		} catch (err) {
			error = message(err);
		}
	}

	async function act(fn: () => Promise<LiveApp>) {
		busy = true;
		error = '';
		try {
			app = await fn();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	// The tab opens right away (popup blockers allow it only in the click),
	// then goes to the sign-in link. Without an opener: the app can't reach Pulse.
	async function open() {
		const tab = window.open('', '_blank');
		error = '';
		try {
			const { url } = await api.openLiveApp(project.id);
			if (tab) {
				tab.opener = null;
				tab.location.href = url;
			} else {
				window.location.href = url;
			}
		} catch (err) {
			tab?.close();
			error = message(err);
		}
	}

	// Its status and output change in the background: refresh while it's up.
	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (active) load();
		}, 3000);
		return () => clearInterval(timer);
	});

	$effect(() => {
		if (app?.status === 'failed') showLog = true;
	});
</script>

{#if app && (manages || (app.enabled && app.configured))}
	<section class="card live">
		<div class="head">
			<strong>Live app</strong>
			{#if app.enabled && app.configured}<StatusBadge status={app.status} />{/if}
			{#if app.url && active}
				{#if project.live_public}
					<a class="url" href={app.url} target="_blank" rel="noopener noreferrer">{app.url.replace(/^https?:\/\//, '')}</a>
					<span class="muted url">public</span>
				{:else}
					<span class="muted url">{app.url.replace(/^https?:\/\//, '')}</span>
				{/if}
			{/if}
			<div class="actions">
				{#if app.enabled && app.configured}
					{#if app.status === 'running'}
						<button type="button" class="primary" onclick={open}><Icon name="external" size={14} /> Open</button>
					{/if}
					<button
						type="button"
						disabled={busy || project.status !== 'ready'}
						title={active ? 'Restart on the latest dev' : 'Start on the latest dev'}
						onclick={() => act(() => api.startLiveApp(project.id))}
					>
						<Icon name={active ? 'refresh' : 'play'} size={14} />
						{active ? 'Restart' : 'Start'}
					</button>
					{#if active}
						<button type="button" disabled={busy} onclick={() => act(() => api.stopLiveApp(project.id))}>
							<Icon name="stop" size={14} /> Stop
						</button>
					{/if}
					{#if app.log}
						<button type="button" class="link" onclick={() => (showLog = !showLog)}>
							{showLog ? 'Hide' : 'Show'} output
						</button>
					{/if}
				{/if}
			</div>
		</div>
		{#if !app.enabled}
			<p class="muted hint">
				Live apps are off on this server: its administrator has to set <code>domain</code> under
				<code>[live]</code> in Pulse's config and restart it.
			</p>
		{:else if !app.configured}
			<p class="muted hint">
				Run this project's dev on the server, at its own address: set how it starts in
				<a href="/projects/{project.id}/edit">Edit</a>.
			</p>
		{/if}
		{#if app.commit_sha && active}
			<p class="muted hint">dev at <code>{app.commit_sha.slice(0, 7)}</code></p>
		{/if}
		{#if app.error}<p class="error">{app.error}</p>{/if}
		{#if error}<p class="error">{error}</p>{/if}
		{#if showLog && app.log}<pre class="log">{app.log}</pre>{/if}
	</section>
{/if}

<style>
	.live {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin-top: 0.75rem;
		padding: 0.75rem 1rem;
	}
	.head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.6rem;
	}
	.url {
		font-size: 0.85rem;
		word-break: break-all;
	}
	.actions {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
		margin-left: auto;
	}
	.actions button {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		padding: 0.25rem 0.7rem;
		font-size: 0.85rem;
	}
	.link {
		border: 0;
		background: none;
		color: var(--accent);
	}
	.hint,
	.error {
		margin: 0;
		font-size: 0.85rem;
	}
	.log {
		max-height: 20rem;
		margin: 0;
		padding: 0.75rem;
		overflow: auto;
		border-radius: 6px;
		background: var(--muted-bg);
		font-size: 0.75rem;
		white-space: pre-wrap;
		word-break: break-all;
	}
</style>
