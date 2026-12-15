<script lang="ts">
	import { goto } from '$app/navigation';
	import { api, type GitHost, type TrackerSource } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import GitHostField from '#lib/GitHostField.svelte';
	import { gitHostService, repoHost } from '#lib/gitHosts.ts';
	import TaskTrackerFields from '#lib/TaskTrackerFields.svelte';

	// 'existing' = a repository URL; 'new' = a repository Pulse creates on a git host.
	let mode = $state<'existing' | 'new'>('existing');
	let form = $state({ name: '', repo_url: '' });
	// '' = not linked to a tracker project.
	let tracker = $state<TrackerSource | ''>('');
	let trackerId = $state('');
	let gitHostId = $state<number | null>(null);
	let busy = $state(false);
	let error = $state('');

	// The new repository: on which of the user's git hosts, called what.
	let hosts = $state<GitHost[] | null>(null);
	let hostsError = $state('');
	let newHostId = $state<number | null>(null);
	// Follows the project's name until edited.
	let repoName = $state('');
	let repoNameEdited = $state(false);
	let isPrivate = $state(true);

	const slug = (s: string) =>
		s
			.normalize('NFD')
			.replace(/[̀-ͯ]/g, '')
			.toLowerCase()
			.replace(/[^a-z0-9_.-]+/g, '-')
			.replace(/^[-.]+|-+$/g, '');
	const shownRepoName = $derived(repoNameEdited ? repoName : slug(form.name));
	const newHost = $derived(hosts?.find((h) => h.id === newHostId));

	$effect(() => {
		api.gitHosts().then(
			(list) => {
				hosts = list;
				newHostId = list[0]?.id ?? null;
			},
			(err) => (hostsError = message(err))
		);
	});

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		const repo =
			mode === 'new'
				? { create_repo: true, repo_name: shownRepoName, private: isPrivate, git_host_id: newHostId }
				: { repo_url: form.repo_url, ...(repoHost(form.repo_url) && { git_host_id: gitHostId }) };
		try {
			const project = await api.createProject({
				name: form.name,
				...repo,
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
		<p class="muted">
			{mode === 'new'
				? 'The repository is created with main and dev branches, then cloned in the background.'
				: 'The repository is checked right away, then cloned in the background.'}
		</p>
	</div>
</div>

<form class="card" onsubmit={submit}>
	<label>Name <input bind:value={form.name} required placeholder="Website" /></label>
	<div class="kinds" role="radiogroup" aria-label="Repository">
		<label class="kind" class:on={mode === 'existing'}>
			<input type="radio" name="repo-mode" value="existing" bind:group={mode} />
			Use existing repository
		</label>
		<label class="kind" class:on={mode === 'new'}>
			<input type="radio" name="repo-mode" value="new" bind:group={mode} />
			Create new repository
		</label>
	</div>
	{#if mode === 'existing'}
		<label>
			Repository URL
			<input bind:value={form.repo_url} required placeholder="https://github.com/org/repo.git" />
			<span class="muted hint">https://, ssh:// or git@. Needs a dev or main branch.</span>
		</label>
		<GitHostField repoUrl={form.repo_url} bind:value={gitHostId} pickDefault />
	{:else}
		<label>
			Git host
			{#if hosts?.length}
				<select bind:value={newHostId} required>
					{#each hosts as h (h.id)}
						<option value={h.id}>{h.name} · {gitHostService(h.source).name} ({h.host})</option>
					{/each}
				</select>
				<span class="muted hint">Created in its account; its token needs permission to create repositories.</span>
			{:else if hosts}
				<span class="muted hint">No git host connected. Connect one in <a href="/settings">Settings</a> first.</span>
			{/if}
			{#if hostsError}<span class="error">{hostsError}</span>{/if}
		</label>
		<label>
			Repository name
			<input
				value={shownRepoName}
				oninput={(e) => {
					repoName = e.currentTarget.value;
					repoNameEdited = true;
				}}
				required
				pattern="[A-Za-z0-9_\-][A-Za-z0-9_.\-]*"
				placeholder="website"
			/>
			{#if newHost?.account && shownRepoName}
				<span class="muted hint">{newHost.host}/{newHost.account}/{shownRepoName}</span>
			{/if}
		</label>
		<label class="check"><input type="checkbox" bind:checked={isPrivate} /> Private repository</label>
	{/if}
	<TaskTrackerFields bind:tracker bind:trackerId />
	{#if error}<p class="error">{error}</p>{/if}
	<div class="buttons">
		<a class="button" href="/projects">Cancel</a>
		<button class="primary" disabled={busy || (mode === 'new' && !newHostId)}>
			{busy ? (mode === 'new' ? 'Creating repository…' : 'Checking repository…') : 'Create project'}
		</button>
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
	.kinds {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
	}
	.kind {
		position: relative;
		flex-direction: row;
		padding: 0.35rem 0.8rem;
		border: 1px solid var(--border);
		border-radius: 999px;
		font-size: 0.85rem;
		cursor: pointer;
	}
	.kind.on {
		border-color: var(--accent);
		background: var(--accent-bg);
		box-shadow: 0 0 0 1px var(--accent);
	}
	.kind input {
		position: absolute;
		opacity: 0;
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
