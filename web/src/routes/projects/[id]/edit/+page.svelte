<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type Project } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';

	const id = $derived(Number(page.params.id));

	let project = $state<Project | null>(null);
	let name = $state('');
	let busy = $state(false);
	let error = $state('');

	$effect(() => {
		api.project(id).then(
			(p) => {
				project = p;
				name = p.name;
			},
			(err) => (error = message(err))
		);
	});

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			await api.updateProject(id, { name });
			goto('/projects');
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	async function remove() {
		if (!confirm(`Delete "${project?.name}"? This removes its clone and all its tasks.`)) return;
		try {
			await api.deleteProject(id);
			goto('/projects');
		} catch (err) {
			error = message(err);
		}
	}
</script>

<div class="page-head">
	<div>
		<a href="/projects">← Projects</a>
		<h1>Edit project</h1>
	</div>
</div>

{#if project}
	<form class="card" onsubmit={save}>
		<label>Name <input bind:value={name} required /></label>
		<dl>
			<dt>Repository</dt>
			<dd>{project.repo_url}</dd>
			<dt>Folder</dt>
			<dd>{project.repo_name}</dd>
			<dt>Branch</dt>
			<dd>{project.branch ?? '—'}</dd>
			<dt>Status</dt>
			<dd><StatusBadge status={project.status} /></dd>
		</dl>
		{#if error}<p class="error">{error}</p>{/if}
		<div class="buttons">
			<button type="button" class="danger" onclick={remove}>Delete project</button>
			<a class="button" href="/projects">Cancel</a>
			<button class="primary" disabled={busy}>Save changes</button>
		</div>
	</form>
{:else if error}
	<p class="error">{error}</p>
{/if}

<style>
	form {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		max-width: 32rem;
		padding: 1.5rem;
	}
	dl {
		display: grid;
		grid-template-columns: auto 1fr;
		gap: 0.4rem 1rem;
		margin: 0;
		font-size: 0.85rem;
	}
	dt {
		color: var(--muted);
	}
	dd {
		margin: 0;
		word-break: break-all;
	}
	.buttons {
		display: flex;
		gap: 0.5rem;
	}
	.buttons .danger {
		margin-right: auto;
	}
	p {
		margin: 0;
	}
</style>
