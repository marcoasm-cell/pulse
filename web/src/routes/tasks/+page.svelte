<script lang="ts">
	import { goto } from '$app/navigation';
	import {
		api,
		type Integration,
		type Project,
		type Task,
		type TasksResponse,
		type TrackerSource
	} from '#lib/api.ts';
	import { message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import NewTask from '#lib/NewTask.svelte';
	import { taskStatusLabel } from '#lib/tasks.ts';
	import { trackerName } from '#lib/trackers.ts';

	type Source = TrackerSource | 'pulse';

	let data = $state<TasksResponse>({ tasks: [], errors: [] });
	let integrations = $state<Integration[]>([]);
	let projects = $state<Project[]>([]);
	let loaded = $state(false);
	let loading = $state(false);
	let adding = $state(false);
	let error = $state('');
	let source = $state<Source | 'all'>('all');
	let search = $state('');

	// Trackers are loaded live, so there's no polling: refresh on demand.
	async function load() {
		loading = true;
		error = '';
		try {
			[data, integrations, projects] = await Promise.all([api.tasks(), api.integrations(), api.projects()]);
			loaded = true;
		} catch (err) {
			error = message(err);
		} finally {
			loading = false;
		}
	}

	$effect(() => {
		load();
	});

	// Pulse's own tasks come first, then the connected trackers.
	const sources = $derived<Source[]>(['pulse', ...integrations.map((i) => i.source)]);
	const visible = $derived.by(() => {
		const q = search.trim().toLowerCase();
		return data.tasks.filter(
			(t) =>
				(source === 'all' || t.source === source) &&
				(!q ||
					[t.key, t.title, t.project, t.status, t.assignee?.name].some((v) => v?.toLowerCase().includes(q)))
		);
	});
	const count = (s: Source) => data.tasks.filter((t) => t.source === s).length;

	// Pulse tasks queue runs from their own page, which links the run to the task.
	// Tracker tasks go to the Runs page with the task as the prompt.
	function runHref(t: Task) {
		if (t.source === 'pulse') return t.url;
		return `/runs?${new URLSearchParams({ prompt: `${t.key} ${t.title}\n\n${t.url}` })}`;
	}
</script>

<div class="page-head">
	<div>
		<h1>Tasks</h1>
		<p class="muted">Your projects' open Pulse tasks, and those assigned to you in your trackers.</p>
	</div>
	<div class="head-actions">
		<button onclick={load} disabled={loading}>
			<span class:spin={loading}><Icon name="refresh" size={16} /></span> Refresh
		</button>
		<button class="primary" onclick={() => (adding = !adding)}><Icon name="plus" size={16} /> New task</button>
	</div>
</div>

{#if adding}
	<div class="card adding fade-up">
		<NewTask {projects} oncreate={(t) => goto(`/tasks/${t.id}`)} />
	</div>
{/if}

{#if error}<p class="error">{error}</p>{/if}
{#each data.errors as e (e.source)}
	<p class="error">
		{trackerName(e.source)}: {e.error}. <a href="/settings">Check the connection</a>
	</p>
{/each}

<div class="toolbar">
	<div class="filters" role="tablist">
		<button role="tab" aria-selected={source === 'all'} class:on={source === 'all'} onclick={() => (source = 'all')}>
			All <span class="n">{data.tasks.length}</span>
		</button>
		{#each sources as s (s)}
			<button role="tab" aria-selected={source === s} class:on={source === s} onclick={() => (source = s)}>
				{trackerName(s)} <span class="n">{count(s)}</span>
			</button>
		{/each}
	</div>
	<input type="search" placeholder="Search tasks" aria-label="Search tasks" bind:value={search} />
</div>

<div class="card table-card">
	<table>
		<thead>
			<tr>
				<th>Task</th>
				<th class="hide-sm">Project</th>
				<th>Status</th>
				<th class="hide-sm">Updated</th>
				<th></th>
			</tr>
		</thead>
		<tbody>
			{#each visible as t (`${t.source}:${t.id}`)}
				<tr>
					<td class="task">
						{#if t.source === 'pulse'}
							<a href={t.url} class="title"><span class="key">{t.key}</span> {t.title}</a>
							<span class="muted small">Pulse · {t.assignee?.name ?? 'unassigned'}</span>
						{:else}
							<a href={t.url} target="_blank" rel="noopener noreferrer" class="title">
								<span class="key">{t.key}</span>
								{t.title}
								<Icon name="external" size={12} />
							</a>
							<span class="muted small">{trackerName(t.source)}</span>
						{/if}
					</td>
					<td class="hide-sm muted">{t.project ?? ''}</td>
					<td>
						{#if t.status}
							<span class="status {t.source === 'pulse' ? t.status : ''}">
								{t.source === 'pulse' ? taskStatusLabel(t.status) : t.status}
							</span>
						{/if}
					</td>
					<td class="hide-sm muted small">{timeAgo(t.updated_at)}</td>
					<td class="actions">
						<a
							class="button"
							href={runHref(t)}
							title={t.source === 'pulse' ? 'Open the task to queue a run for it' : 'Queue an agent run for this task'}
						>
							<Icon name="runs" size={14} /> Run
						</a>
					</td>
				</tr>
			{:else}
				<tr>
					<td colspan="5" class="empty muted">
						{#if !loaded}
							Loading…
						{:else if data.tasks.length === 0}
							No open tasks. Add one with “New task”{integrations.length === 0
								? ', or connect a tracker in Settings'
								: ''}.
						{:else}
							No tasks match.
						{/if}
					</td>
				</tr>
			{/each}
		</tbody>
	</table>
</div>

{#if loaded && integrations.length === 0}
	<p class="muted hint">
		Tasks from Jira, Trello, OpenProject, GitHub, GitLab or Linear show up here too once you
		<a href="/settings">connect a tracker</a>.
	</p>
{/if}

<style>
	.head-actions {
		display: flex;
		gap: 0.5rem;
	}
	.head-actions button {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}
	.adding {
		margin-bottom: 1rem;
	}
	.hint {
		font-size: 0.85rem;
		margin-top: 0.75rem;
	}
	.spin {
		display: inline-flex;
		animation: spin 1s linear infinite;
	}
	@keyframes spin {
		to {
			transform: rotate(360deg);
		}
	}
	.toolbar {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: 0.75rem;
		flex-wrap: wrap;
		margin-bottom: 1rem;
	}
	.toolbar input {
		flex: 0 1 16rem;
		min-width: 0;
	}
	.filters {
		display: flex;
		gap: 0.4rem;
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
	.task {
		display: flex;
		flex-direction: column;
		min-width: 0;
	}
	.title {
		color: var(--text);
		font-weight: 600;
		text-decoration: none;
	}
	.title:hover {
		color: var(--accent);
	}
	.key {
		color: var(--muted);
		font-weight: 500;
		font-variant-numeric: tabular-nums;
		margin-right: 0.25rem;
	}
	.small {
		font-size: 0.8rem;
	}
	.status {
		display: inline-block;
		padding: 0.1rem 0.55rem;
		border-radius: 999px;
		font-size: 0.75rem;
		font-weight: 600;
		white-space: nowrap;
		background: var(--muted-bg);
		color: var(--muted);
	}
	.status.in_progress {
		background: var(--info-bg);
		color: var(--info);
	}
	.status.in_review {
		background: var(--accent-bg);
		color: var(--accent);
	}
	.actions {
		text-align: right;
	}
	.actions .button {
		padding: 0.25rem 0.6rem;
		font-size: 0.8rem;
		white-space: nowrap;
	}
	.empty {
		padding: 2rem;
		text-align: center;
	}
	@media (max-width: 760px) {
		.hide-sm {
			display: none;
		}
	}
</style>
