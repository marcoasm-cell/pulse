<script lang="ts">
	// Quick "new Pulse task" form: a title, and the project when it isn't fixed.
	// The description, assignee and status are set on the task's page.
	import { api, type Project, type PulseTask } from './api';
	import { message } from './format';
	import Icon from './Icon.svelte';

	let {
		projectId,
		projects = [],
		oncreate
	}: {
		// Fixed project (project page); otherwise one is picked from `projects`.
		projectId?: number;
		projects?: Project[];
		oncreate: (t: PulseTask) => void;
	} = $props();

	let title = $state('');
	let picked = $state(0);
	let busy = $state(false);
	let error = $state('');
	const project = $derived(projectId ?? picked);

	$effect(() => {
		if (!projectId && !picked && projects.length) picked = projects[0].id;
	});

	async function create(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			const task = await api.createTask(project, { title });
			title = '';
			oncreate(task);
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

<form class="new-task" onsubmit={create}>
	<input bind:value={title} placeholder="New task: what needs doing?" aria-label="Task title" required maxlength="300" />
	{#if !projectId}
		<select bind:value={picked} aria-label="Project" required>
			{#each projects as p (p.id)}
				<option value={p.id}>{p.name}</option>
			{:else}
				<option value={0} disabled>No projects</option>
			{/each}
		</select>
	{/if}
	<button class="primary" disabled={busy || !project}><Icon name="plus" size={16} /> Add task</button>
</form>
{#if error}<p class="error">{error}</p>{/if}

<style>
	.new-task {
		display: flex;
		gap: 0.5rem;
		flex-wrap: wrap;
	}
	.new-task input {
		flex: 1 1 16rem;
		min-width: 0;
	}
	.new-task select {
		flex: 0 1 12rem;
		min-width: 0;
	}
	.new-task button {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
		white-space: nowrap;
	}
	.error {
		margin: 0.5rem 0 0;
	}
</style>
