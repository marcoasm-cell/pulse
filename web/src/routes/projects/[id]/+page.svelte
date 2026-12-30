<script lang="ts">
	import { page } from '$app/state';
	import { api, type Provider, type Project, type ProjectMember, type AgentRun, type PulseTask, type User } from '#lib/api.ts';
	import { initials, message } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import LiveAppCard from '#lib/LiveAppCard.svelte';
	import { session } from '#lib/session.svelte.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';
	import PreparationCard from '#lib/PreparationCard.svelte';
	import NewTask from '#lib/NewTask.svelte';
	import RunItem from '#lib/RunItem.svelte';
	import PromptInput, { type PromptImage } from '#lib/PromptInput.svelte';
	import AgentPicker from '#lib/AgentPicker.svelte';
	import { runBlocked, runNote } from '#lib/runs.ts';
	import { trackerName } from '#lib/trackers.ts';

	const id = $derived(Number(page.params.id));

	let project = $state<Project | null>(null);
	let runs = $state<AgentRun[]>([]);
	let tasks = $state<PulseTask[]>([]);
	let showDone = $state(false);
	const openTasks = $derived(tasks.filter((t) => t.status !== 'done'));
	const doneCount = $derived(tasks.length - openTasks.length);
	let prompt = $state('');
	let images = $state<PromptImage[]>([]);
	let provider = $state<Provider | ''>('');
	let model = $state('');
	let queueing = $state(false);
	let error = $state('');

	// Members see the project; only admins assign them.
	let members = $state<ProjectMember[]>([]);
	let users = $state<User[]>([]);
	let assignee = $state('');
	const admin = $derived(session.user?.admin ?? false);
	const manages = $derived(admin || project?.user_id === session.user?.id);
	// Users that can still be assigned: not the owner, not already a member.
	const assignable = $derived(
		users.filter((u) => u.id !== project?.user_id && !members.some((m) => m.user_id === u.id))
	);

	async function load() {
		try {
			[project, runs, tasks] = await Promise.all([
				api.project(id),
				api.runs({ project_id: id, limit: 50 }),
				api.projectTasks(id)
			]);
		} catch (err) {
			error = message(err);
		}
	}

	async function loadMembers() {
		try {
			[members, users] = await Promise.all([api.members(id), admin ? api.users() : []]);
		} catch (err) {
			error = message(err);
		}
	}

	async function assign(e: SubmitEvent) {
		e.preventDefault();
		try {
			await api.addMember(id, Number(assignee));
			assignee = '';
			await loadMembers();
		} catch (err) {
			error = message(err);
		}
	}

	async function unassign(m: ProjectMember) {
		try {
			await api.removeMember(id, m.user_id);
			await loadMembers();
		} catch (err) {
			error = message(err);
		}
	}

	$effect(() => {
		loadMembers();
	});

	let commandBusy = $state('');

	async function runCommand(name: string) {
		commandBusy = name;
		error = '';
		try {
			await api.runCommand(id, name);
			await load();
		} catch (err) {
			error = message(err);
		} finally {
			commandBusy = '';
		}
	}

	// Promotions anyone on the project can queue; main only for the owner or an admin.
	type Promotion = { from: 'dev' | 'staging'; to: 'staging' | 'main' };
	const promotions = $derived<Promotion[]>([
		{ from: 'dev', to: 'staging' },
		...(manages
			? ([
					{ from: 'staging', to: 'main' },
					{ from: 'dev', to: 'main' }
				] as Promotion[])
			: [])
	]);

	async function promote({ from, to }: Promotion) {
		if (to === 'main' && !confirm(`Merge ${from} into main and push it?`)) return;
		commandBusy = `${from}:${to}`;
		error = '';
		try {
			await api.promote(id, to, from);
			await load();
		} catch (err) {
			error = message(err);
		} finally {
			commandBusy = '';
		}
	}

	async function submit() {
		queueing = true;
		error = '';
		try {
			await api.createRun({
				project_id: id,
				prompt,
				images,
				provider: provider || undefined,
				model: model.trim() || undefined
			});
			prompt = '';
			images = [];
			await load();
		} catch (err) {
			error = message(err);
		} finally {
			queueing = false;
		}
	}

	// Run and clone status change in the background; refresh while anything is pending.
	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (
				project?.status === 'cloning' ||
				runs.some((t) => t.status === 'queued' || t.status === 'running')
			)
				load();
		}, 3000);
		return () => clearInterval(timer);
	});
</script>

<div class="page-head">
	<div>
		<a href="/projects">← Projects</a>
		{#if project}
			<h1>{project.name} <StatusBadge status={project.status} /></h1>
			<p class="muted">
				{project.repo_url}{project.branch ? ` · ${project.branch}` : ''}{project.task_tracker
					? ` · ${trackerName(project.task_tracker)}`
					: ''}
			</p>
		{/if}
	</div>
	<div class="head-actions">
		{#if project?.status === 'ready'}
			<a class="button" href="/chats?project={id}"><Icon name="chat" size={16} /> Chat</a>
			<a class="button" href="/projects/{id}/files"><Icon name="file" size={16} /> Files</a>
			<a class="button" href="/projects/{id}/terminal"><Icon name="terminal" size={16} /> Terminal</a>
		{/if}
		{#if project && manages}
			<a class="button" href="/projects/{id}/edit"><Icon name="edit" size={16} /> Edit</a>
		{/if}
	</div>
</div>

{#if project?.error}<pre class="error">{project.error}</pre>{/if}
{#if error}<p class="error">{error}</p>{/if}

<div class="new-run">
	<PromptInput
		rows={3}
		bind:value={prompt}
		bind:images
		draftKey="project-{id}"
		busy={queueing}
		disabledReason={project ? runBlocked(project) : ''}
		note={runNote(project)}
		onsubmit={submit}
	>
		{#snippet controls()}<AgentPicker bind:provider bind:model />{/snippet}
	</PromptInput>
</div>

{#if project?.commands.length}
	<div class="commands" aria-label="Commands">
		<span class="muted">Run</span>
		{#each project.commands as c (c.name)}
			<button
				type="button"
				title={c.command}
				disabled={project.status !== 'ready' || commandBusy !== ''}
				onclick={() => runCommand(c.name)}><code>{c.name}</code></button
			>
		{/each}
	</div>
{:else if project && manages}
	<p class="muted commands-hint">
		Add commands (tests, lint, build…) in <a href="/projects/{id}/edit">Edit</a> to run them from here.
	</p>
{/if}

{#if project?.status === 'ready'}
	<div class="commands" aria-label="Promote">
		<span class="muted">Promote</span>
		{#each promotions as p (`${p.from}:${p.to}`)}
			<button
				type="button"
				title="Bring {p.to} up to {p.from} (fast-forward, or a merge commit)"
				disabled={commandBusy !== ''}
				onclick={() => promote(p)}><code>{p.from} → {p.to}</code></button
			>
		{/each}
	</div>
{/if}

{#if project?.status === 'ready'}
	{#key project.id}<PreparationCard {project} {manages} onchange={load} />{/key}
{/if}

{#if project}
	{#key project.id}<LiveAppCard {project} {manages} />{/key}
{/if}

<div class="split">
<section>
<h2>Tasks</h2>
<div class="card tasks">
	<NewTask projectId={id} oncreate={(t) => (tasks = [t, ...tasks])} />
	<ul>
		{#each showDone ? tasks : openTasks as t (t.id)}
			<li>
				<StatusBadge status={t.status} />
				<a href="/tasks/{t.id}" class="task-title"><span class="muted">#{t.id}</span> {t.title}</a>
				{#if t.assignee}<span class="avatar" title={t.assignee.name}>{initials(t.assignee.name)}</span>{/if}
			</li>
		{:else}
			<li class="muted">No open tasks.</li>
		{/each}
	</ul>
	{#if doneCount}
		<button type="button" class="toggle" onclick={() => (showDone = !showDone)}>
			{showDone ? 'Hide' : 'Show'} {doneCount} done
		</button>
	{/if}
</div>
</section>

<section>
<h2>Members</h2>
<div class="card members">
	<ul>
		{#each members as m (m.user_id)}
			<li>
				<span class="avatar">{initials(m.user.name)}</span>
				<strong>{m.user.name}</strong>
				<span class="muted">{m.user.email}</span>
				{#if admin}
					<button type="button" class="remove" onclick={() => unassign(m)}>Remove</button>
				{/if}
			</li>
		{:else}
			<li class="muted">Only the owner{admin ? ' and admins' : ''} can see this project.</li>
		{/each}
	</ul>
	{#if admin && assignable.length}
		<form onsubmit={assign}>
			<select bind:value={assignee} required>
				<option value="" disabled>Assign a user…</option>
				{#each assignable as u (u.id)}
					<option value={String(u.id)}>{u.name} ({u.email})</option>
				{/each}
			</select>
			<button class="primary" disabled={!assignee}>Assign</button>
		</form>
	{/if}
</div>
</section>
</div>

<h2>Runs</h2>
<ul class="card">
	{#each runs as t (t.id)}
		<RunItem run={t} onchange={load} />
	{:else}
		<li class="muted empty">No runs yet.</li>
	{/each}
</ul>

<style>
	.commands {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.5rem;
		margin-top: 0.75rem;
		font-size: 0.85rem;
	}
	.commands button {
		padding: 0.25rem 0.7rem;
	}
	.commands-hint {
		margin: 0.75rem 0 0;
		font-size: 0.85rem;
	}
	.head-actions {
		display: flex;
		gap: 0.5rem;
	}
	h1 {
		display: flex;
		align-items: center;
		gap: 0.75rem;
	}
	.new-run {
		margin-bottom: 0.5rem;
	}
	form {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin-bottom: 1.5rem;
	}
	form button.primary {
		align-self: flex-end;
	}
	h2 {
		margin-bottom: 0.75rem;
	}
	.members,
	.tasks {
		margin-bottom: 1.5rem;
	}
	.tasks :global(.new-task) {
		margin-bottom: 0.75rem;
	}
	.tasks ul {
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.tasks li {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		list-style: none;
		padding: 0.35rem 0;
	}
	.task-title {
		flex: 1;
		min-width: 0;
		color: var(--text);
		text-decoration: none;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.task-title:hover {
		color: var(--accent);
	}
	.toggle {
		margin-top: 0.5rem;
		padding: 0.15rem 0.6rem;
		font-size: 0.8rem;
	}
	.members ul {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		overflow: visible;
	}
	.members li {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		list-style: none;
	}
	.members .remove {
		margin-left: auto;
		padding: 0.1rem 0.5rem;
		font-size: 0.75rem;
	}
	.members form {
		flex-direction: row;
		margin: 0.75rem 0 0;
	}
	.members select {
		flex: 1;
	}
	ul {
		margin: 0;
		padding: 0;
		overflow: hidden;
	}
	.empty {
		list-style: none;
		padding: 1rem;
	}
	/* Wide screens: tasks and members side by side. */
	@media (min-width: 1600px) {
		.split {
			display: grid;
			grid-template-columns: minmax(0, 2fr) minmax(0, 1fr);
			gap: 1rem;
			align-items: start;
		}
	}
</style>
