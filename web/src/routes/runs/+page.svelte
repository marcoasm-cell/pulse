<script lang="ts">
	import { page } from '$app/state';
	import { api, type Project, type AgentRun, type Provider } from '#lib/api.ts';
	import AgentPicker from '#lib/AgentPicker.svelte';
	import { message } from '#lib/format.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';
	import RunItem from '#lib/RunItem.svelte';
	import PromptInput, { type PromptImage } from '#lib/PromptInput.svelte';
	import { runNote } from '#lib/runs.ts';

	type Filter = 'all' | 'active' | 'review';

	let runs = $state<AgentRun[]>([]);
	let projects = $state<Project[]>([]);
	let loaded = $state(false);
	let error = $state('');
	let filter = $state<Filter>('all');
	// "Run" on the Tasks page links here with the task as the prompt.
	let form = $state({
		project_id: Number(page.url.searchParams.get('project')) || 0,
		prompt: page.url.searchParams.get('prompt') ?? '',
		provider: '' as Provider | '',
		model: ''
	});
	let images = $state<PromptImage[]>([]);
	let busy = $state(false);

	async function load() {
		try {
			[runs, projects] = await Promise.all([
				// Reviewed and rejected runs are done with, and finished command, terminal
				// and promote runs aren't reviewed; they only show on the project page.
				api.runs({ open: true, limit: 500 }),
				api.projects()
			]);
			loaded = true;
		} catch (err) {
			error = message(err);
		}
	}

	async function create() {
		busy = true;
		error = '';
		try {
			await api.createRun({
				project_id: form.project_id,
				prompt: form.prompt,
				images,
				provider: form.provider || undefined,
				model: form.model.trim() || undefined
			});
			form.prompt = '';
			images = [];
			await load();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	$effect(() => {
		load();
		const timer = setInterval(load, 4000);
		return () => clearInterval(timer);
	});

	const ready = $derived(projects.filter((p) => p.status === 'ready'));
	$effect(() => {
		if (!form.project_id && ready.length) form.project_id = ready[0].id;
	});
	const selected = $derived(ready.find((p) => p.id === form.project_id));

	const matches: Record<Filter, (t: AgentRun) => boolean> = {
		all: () => true,
		active: (t) => t.status === 'queued' || t.status === 'running',
		review: (t) => t.status === 'completed' || t.status === 'held' || t.status === 'failed'
	};
	// Running first, then the queue in pickup order, then the newest finished.
	const rank = (t: AgentRun) => (t.status === 'running' ? 0 : t.status === 'queued' ? 1 : 2);
	const order = (a: AgentRun, b: AgentRun) =>
		rank(a) - rank(b) ||
		(rank(a) === 1 ? a.created_at.localeCompare(b.created_at) : b.created_at.localeCompare(a.created_at));

	const groups = $derived(
		projects
			.map((project) => ({
				project,
				runs: runs.filter((t) => t.project_id === project.id && matches[filter](t)).sort(order)
			}))
			.filter((g) => g.runs.length > 0)
			.sort((a, b) => rank(a.runs[0]) - rank(b.runs[0]) || a.project.name.localeCompare(b.project.name))
	);
	const counts = $derived({
		all: runs.length,
		active: runs.filter(matches.active).length,
		review: runs.filter(matches.review).length
	});
</script>

<div class="page-head">
	<div>
		<h1>Runs</h1>
		<p class="muted">Agent runs not yet reviewed or rejected, by project.</p>
	</div>
</div>

<div class="new">
	<PromptInput
		rows={2}
		bind:value={form.prompt}
		bind:images
		draftKey="runs"
		{busy}
		disabledReason={loaded && !ready.length ? 'No project is ready: add one, or wait for its clone.' : ''}
		note={runNote(selected)}
		onsubmit={create}
	>
		{#snippet controls()}
			<select class="project" bind:value={form.project_id} aria-label="Project" title="The project it works on">
				{#each ready as p (p.id)}
					<option value={p.id}>{p.name}</option>
				{:else}
					<option value={0} disabled>No ready projects</option>
				{/each}
			</select>
			<AgentPicker bind:provider={form.provider} bind:model={form.model} />
		{/snippet}
	</PromptInput>
</div>

{#if error}<p class="error">{error}</p>{/if}

<div class="filters" role="tablist">
	{#each [['all', 'All'], ['active', 'Running & queued'], ['review', 'To review']] as const as [key, label] (key)}
		<button role="tab" aria-selected={filter === key} class:on={filter === key} onclick={() => (filter = key)}>
			{label} <span class="n">{counts[key]}</span>
		</button>
	{/each}
</div>

<div class="groups">
{#each groups as g (g.project.id)}
	<section class="card group fade-up">
		<header>
			<a href="/projects/{g.project.id}" class="name">{g.project.name}</a>
			<StatusBadge status={g.project.status} />
			<span class="muted small">
				{g.runs.length} run{g.runs.length === 1 ? '' : 's'}{g.project.branch
					? ` · ${g.project.branch}`
					: ''}
			</span>
		</header>
		<ul>
			{#each g.runs as t (t.id)}
				<RunItem run={t} onchange={load} />
			{/each}
		</ul>
	</section>
{:else}
	<div class="card empty muted">
		{#if !loaded}
			Loading…
		{:else if filter === 'all'}
			Nothing here. Every run has been reviewed. 🎉
		{:else}
			No runs match this filter.
		{/if}
	</div>
{/each}
</div>

<style>
	.new {
		margin-bottom: 1.5rem;
	}
	.project {
		max-width: 12rem;
		padding: 0.2rem 0.45rem;
		font-size: 0.78rem;
		border-radius: 6px;
		background: var(--muted-bg);
	}
	.filters {
		display: flex;
		gap: 0.4rem;
		margin-bottom: 1rem;
		flex-wrap: wrap;
	}
	.filters button {
		border-radius: 999px;
		padding: 0.3rem 0.85rem;
		font-size: 0.85rem;
		color: var(--muted);
	}
	.filters button.on {
		background: var(--accent-bg);
		border-color: var(--accent);
		color: var(--accent);
		font-weight: 600;
	}
	.n {
		margin-left: 0.25rem;
		font-variant-numeric: tabular-nums;
		opacity: 0.8;
	}
	.group {
		padding: 0;
		margin-bottom: 1rem;
		overflow: hidden;
	}
	.group header {
		display: flex;
		align-items: center;
		gap: 0.75rem;
		padding: 0.75rem 1rem;
		border-bottom: 1px solid var(--border);
		background: var(--muted-bg);
	}
	.name {
		font-weight: 700;
		color: var(--text);
		text-decoration: none;
	}
	.name:hover {
		color: var(--accent);
	}
	.small {
		font-size: 0.8rem;
		margin-left: auto;
	}
	ul {
		margin: 0;
		padding: 0;
	}
	.empty {
		padding: 2rem;
		text-align: center;
	}
	/* Ultra-wide: project groups side by side. */
	@media (min-width: 2200px) {
		.groups {
			display: grid;
			grid-template-columns: repeat(2, minmax(0, 1fr));
			gap: 0 1rem;
			align-items: start;
		}
		.groups > .empty {
			grid-column: 1 / -1;
		}
	}
</style>
