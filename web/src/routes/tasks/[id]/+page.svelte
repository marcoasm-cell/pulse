<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import {
		api,
		type AgentRun,
		type Person,
		type Project,
		type PulseTask,
		type PulseTaskInput,
		type TaskStatus
	} from '#lib/api.ts';
	import { message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import RunItem from '#lib/RunItem.svelte';
	import PromptInput, { type PromptImage } from '#lib/PromptInput.svelte';
	import StatusBadge from '#lib/StatusBadge.svelte';
	import { taskPrompt, taskStatuses } from '#lib/tasks.ts';

	const id = $derived(Number(page.params.id));

	let task = $state<PulseTask | null>(null);
	let project = $state<Project | null>(null);
	let assignees = $state<Person[]>([]);
	let runs = $state<AgentRun[]>([]);
	let error = $state('');

	// Title and description are edited together; status and assignee save on change.
	let editing = $state(false);
	let draft = $state({ title: '', description: '' });
	let saving = $state(false);

	let prompt = $state('');
	let images = $state<PromptImage[]>([]);
	let queueing = $state(false);

	async function load() {
		try {
			task = await api.task(id);
			[project, assignees, runs] = await Promise.all([
				api.project(task.project_id),
				api.assignees(task.project_id),
				api.runs({ task_id: id, limit: 100 })
			]);
		} catch (err) {
			error = message(err);
		}
	}

	// Runs (and so the task's status) change in the background while one is pending.
	async function refresh() {
		try {
			[task, runs] = await Promise.all([api.task(id), api.runs({ task_id: id, limit: 100 })]);
		} catch (err) {
			error = message(err);
		}
	}

	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (runs.some((r) => r.status === 'queued' || r.status === 'running')) refresh();
		}, 3000);
		return () => clearInterval(timer);
	});

	// The run form starts from the task, until the user types their own prompt.
	$effect(() => {
		if (task && !prompt) prompt = taskPrompt(task);
	});

	async function save(changes: PulseTaskInput) {
		if (!task) return;
		saving = true;
		error = '';
		try {
			task = await api.updateTask(task.id, changes);
			return true;
		} catch (err) {
			error = message(err);
			return false;
		} finally {
			saving = false;
		}
	}

	function edit() {
		if (!task) return;
		draft = { title: task.title, description: task.description };
		editing = true;
	}

	async function saveText(e: SubmitEvent) {
		e.preventDefault();
		if (await save(draft)) editing = false;
	}

	async function remove() {
		if (!task || !confirm(`Delete task #${task.id}? Its runs are kept.`)) return;
		try {
			await api.deleteTask(task.id);
			goto('/tasks');
		} catch (err) {
			error = message(err);
		}
	}

	async function queue(e: SubmitEvent) {
		e.preventDefault();
		if (!task) return;
		queueing = true;
		error = '';
		try {
			await api.createRun({ project_id: task.project_id, prompt, task_id: task.id, images });
			images = [];
			await refresh();
		} catch (err) {
			error = message(err);
		} finally {
			queueing = false;
		}
	}
</script>

<div class="page-head">
	<div class="head">
		<a href="/tasks">← Tasks</a>
		{#if task}
			{#if editing}
				<form class="edit" onsubmit={saveText}>
					<input bind:value={draft.title} required maxlength="300" aria-label="Title" />
					<textarea
						rows="8"
						bind:value={draft.description}
						placeholder="Description (Markdown): context, acceptance criteria, links…"
						aria-label="Description"
					></textarea>
					<div class="buttons">
						<button type="button" onclick={() => (editing = false)}>Cancel</button>
						<button class="primary" disabled={saving}>Save</button>
					</div>
				</form>
			{:else}
				<h1><span class="key">#{task.id}</span> {task.title}</h1>
				<p class="muted sub">
					<StatusBadge status={task.status} />
					{#if project}<a href="/projects/{project.id}">{project.name}</a> ·{/if}
					updated {timeAgo(task.updated_at)}
				</p>
			{/if}
		{/if}
	</div>
	{#if task && !editing}
		<div class="actions">
			<button onclick={edit}><Icon name="edit" size={16} /> Edit</button>
			<button class="danger" onclick={remove}>Delete</button>
		</div>
	{/if}
</div>

{#if error}<p class="error">{error}</p>{/if}

{#if task}
	<div class="layout">
		<section class="card description">
			{#if task.description}
				<div class="text">{task.description}</div>
			{:else}
				<p class="muted">No description. <button class="link" onclick={edit}>Add one</button></p>
			{/if}
		</section>

		<aside class="card meta">
			<label>
				Status
				<select
					value={task.status}
					disabled={saving}
					onchange={(e) => save({ status: e.currentTarget.value as TaskStatus })}
				>
					{#each taskStatuses as s (s.id)}
						<option value={s.id}>{s.label}</option>
					{/each}
				</select>
			</label>
			<label>
				Assignee
				<select
					value={task.assignee_id ?? ''}
					disabled={saving}
					onchange={(e) => save({ assignee_id: e.currentTarget.value ? Number(e.currentTarget.value) : null })}
				>
					<option value="">Unassigned</option>
					{#each assignees as u (u.id)}
						<option value={u.id}>{u.name}</option>
					{/each}
					{#if task.assignee && !assignees.some((u) => u.id === task?.assignee_id)}
						<option value={task.assignee.id}>{task.assignee.name}</option>
					{/if}
				</select>
			</label>
			<p class="muted small">
				Runs move the status: in progress when queued, in review when one completes, done when it's
				reviewed.
			</p>
		</aside>
	</div>

	<h2>Runs</h2>
	<form class="card run" onsubmit={queue}>
		<PromptInput rows={4} bind:value={prompt} bind:images required placeholder="" />
		<div class="buttons">
			{#if project && project.status !== 'ready'}
				<span class="muted small">The project is {project.status}.</span>
			{/if}
			<button class="primary" disabled={queueing || project?.status !== 'ready'}>
				<Icon name="runs" size={16} /> Queue run
			</button>
		</div>
	</form>

	<ul class="card runs">
		{#each runs as r (r.id)}
			<RunItem run={r} onchange={refresh} />
		{:else}
			<li class="muted empty">No runs for this task yet.</li>
		{/each}
	</ul>
{/if}

<style>
	.head {
		flex: 1;
		min-width: 0;
	}
	h1 {
		margin: 0.25rem 0;
		overflow-wrap: anywhere;
	}
	.sub {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		flex-wrap: wrap;
		margin: 0;
	}
	.key {
		color: var(--muted);
		font-weight: 500;
	}
	.actions {
		display: flex;
		gap: 0.5rem;
	}
	.actions button {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
	}
	.edit {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		margin-top: 0.5rem;
	}
	.edit input {
		font-size: 1.2rem;
		font-weight: 700;
	}
	.buttons {
		display: flex;
		align-items: center;
		justify-content: flex-end;
		gap: 0.5rem;
	}
	.layout {
		display: grid;
		grid-template-columns: minmax(0, 1fr) 16rem;
		gap: 1rem;
		margin-bottom: 1.5rem;
	}
	.description .text {
		white-space: pre-wrap;
		overflow-wrap: anywhere;
		line-height: 1.55;
	}
	.description p {
		margin: 0;
	}
	.link {
		border: none;
		background: none;
		padding: 0;
		color: var(--accent);
		cursor: pointer;
	}
	.meta {
		display: flex;
		flex-direction: column;
		gap: 0.85rem;
		align-self: start;
	}
	.small {
		font-size: 0.8rem;
		margin: 0;
	}
	h2 {
		margin-bottom: 0.75rem;
	}
	.run {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin-bottom: 1rem;
	}
	.run .buttons button {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
	}
	.runs {
		margin: 0;
		padding: 0;
		overflow: hidden;
	}
	.empty {
		list-style: none;
		padding: 1rem;
	}
	@media (min-width: 1600px) {
		.layout {
			grid-template-columns: minmax(0, 1fr) 20rem;
		}
	}
	@media (max-width: 760px) {
		.layout {
			grid-template-columns: minmax(0, 1fr);
		}
	}
</style>
