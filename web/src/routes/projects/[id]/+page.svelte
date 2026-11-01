<script lang="ts">
	import { page } from '$app/state';
	import { api, type Project, type ProjectMember, type Task, type User } from '#lib/api.ts';
	import { initials, message } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import { session } from '#lib/session.svelte.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';
	import TaskItem from '#lib/TaskItem.svelte';

	const id = $derived(Number(page.params.id));

	let project = $state<Project | null>(null);
	let tasks = $state<Task[]>([]);
	let prompt = $state('');
	let followUp = $state<Task | null>(null);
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
			[project, tasks] = await Promise.all([
				api.project(id),
				api.tasks({ project_id: id, limit: 50 })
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

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		try {
			await api.createTask({ project_id: id, prompt, parent_task_id: followUp?.id });
			prompt = '';
			followUp = null;
			await load();
		} catch (err) {
			error = message(err);
		}
	}

	// Task and clone status change in the background; refresh while anything is pending.
	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (
				project?.status === 'cloning' ||
				tasks.some((t) => t.status === 'queued' || t.status === 'running')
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
			<p class="muted">{project.repo_url}{project.branch ? ` · ${project.branch}` : ''}</p>
		{/if}
	</div>
	{#if project && manages}
		<a class="button" href="/projects/{id}/edit"><Icon name="edit" size={16} /> Edit</a>
	{/if}
</div>

{#if project?.error}<pre class="error">{project.error}</pre>{/if}
{#if error}<p class="error">{error}</p>{/if}

<form class="card" onsubmit={submit}>
	{#if followUp}
		<p class="muted">
			Follow-up to #{followUp.id}
			<button type="button" onclick={() => (followUp = null)}>clear</button>
		</p>
	{/if}
	<textarea rows="4" placeholder="What should the agent do?" bind:value={prompt} required
	></textarea>
	<button class="primary" disabled={project?.status !== 'ready'}>Queue task</button>
</form>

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

<h2>Tasks</h2>
<ul class="card">
	{#each tasks as t (t.id)}
		<TaskItem task={t} onchange={load} onfollowup={(task) => (followUp = task)} />
	{:else}
		<li class="muted empty">No tasks yet.</li>
	{/each}
</ul>

<style>
	h1 {
		display: flex;
		align-items: center;
		gap: 0.75rem;
	}
	form {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin-bottom: 1.5rem;
	}
	form p {
		margin: 0;
	}
	form button.primary {
		align-self: flex-end;
	}
	h2 {
		margin-bottom: 0.75rem;
	}
	.members {
		margin-bottom: 1.5rem;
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
</style>
