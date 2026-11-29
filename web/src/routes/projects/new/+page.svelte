<script lang="ts">
	import { goto } from '$app/navigation';
	import { api, type TrackerSource } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import GitHostField from '#lib/GitHostField.svelte';
	import { repoHost } from '#lib/gitHosts.ts';
	import TaskTrackerFields from '#lib/TaskTrackerFields.svelte';

	let form = $state({ name: '', repo_url: '' });
	// '' = not linked to a tracker project.
	let tracker = $state<TrackerSource | ''>('');
	let trackerId = $state('');
	let gitHostId = $state<number | null>(null);
	let busy = $state(false);
	let error = $state('');

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			const project = await api.createProject({
				...form,
				...(repoHost(form.repo_url) && { git_host_id: gitHostId }),
				...(tracker && { task_tracker: tracker, task_tracker_id: trackerId })
			});
			goto(`/projects/${project.id}`);
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

<div class="page-head">
	<div>
		<a href="/projects">← Projects</a>
		<h1>New project</h1>
		<p class="muted">The repository is checked right away, then cloned in the background.</p>
	</div>
</div>

<form class="card" onsubmit={submit}>
	<label>Name <input bind:value={form.name} required placeholder="Website" /></label>
	<label>
		Repository URL
		<input bind:value={form.repo_url} required placeholder="https://github.com/org/repo.git" />
		<span class="muted hint">https://, ssh:// or git@. Needs a dev or main branch.</span>
	</label>
	<GitHostField repoUrl={form.repo_url} bind:value={gitHostId} pickDefault />
	<TaskTrackerFields bind:tracker bind:trackerId />
	{#if error}<p class="error">{error}</p>{/if}
	<div class="buttons">
		<a class="button" href="/projects">Cancel</a>
		<button class="primary" disabled={busy}>{busy ? 'Checking repository…' : 'Create project'}</button>
	</div>
</form>

<style>
	form {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		max-width: 32rem;
		padding: 1.5rem;
	}
	.hint {
		font-size: 0.75rem;
		font-weight: 400;
	}
	.buttons {
		display: flex;
		justify-content: flex-end;
		gap: 0.5rem;
	}
	p {
		margin: 0;
	}
</style>
