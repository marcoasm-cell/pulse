<script lang="ts">
	import { api, type Project } from '#lib/api.ts';
	import { message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import { session } from '#lib/session.svelte.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';

	let projects = $state<Project[]>([]);
	let loaded = $state(false);
	let error = $state('');

	// Owners and admins rename, re-clone and delete projects.
	const manages = (p: Project) => session.user?.admin || p.user_id === session.user?.id;

	async function load() {
		try {
			projects = await api.projects();
			loaded = true;
		} catch (err) {
			error = message(err);
		}
	}

	// Poll while any clone is in progress.
	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (projects.some((p) => p.status === 'cloning')) load();
		}, 3000);
		return () => clearInterval(timer);
	});
</script>

<div class="page-head">
	<div>
		<h1>Projects</h1>
		<p class="muted">Git repositories the agents work on.</p>
	</div>
	<a class="button primary" href="/projects/new"><Icon name="plus" size={16} /> New project</a>
</div>

{#if error}<p class="error">{error}</p>{/if}

<div class="card table-card">
	<table>
		<thead>
			<tr>
				<th>Name</th>
				<th>Repository</th>
				<th>Branch</th>
				<th>Status</th>
				<th>Created</th>
				<th></th>
			</tr>
		</thead>
		<tbody>
			{#each projects as p (p.id)}
				<tr>
					<td><a class="name" href="/projects/{p.id}">{p.name}</a></td>
					<td class="muted repo">{p.repo_url}</td>
					<td class="muted">{p.branch ?? '—'}</td>
					<td>
						<StatusBadge status={p.status} />
						{#if p.status === 'failed' && manages(p)}
							<button class="retry" onclick={() => api.retryClone(p.id).then(load, (e) => (error = message(e)))}>
								Retry
							</button>
						{/if}
					</td>
					<td class="muted">{timeAgo(p.created_at)}</td>
					<td class="actions">
						{#if manages(p)}
							<a class="button" href="/projects/{p.id}/edit" title="Edit"><Icon name="edit" size={14} /></a>
						{/if}
					</td>
				</tr>
			{:else}
				<tr>
					<td colspan="6" class="muted empty">
						{#if loaded}No projects yet. <a href="/projects/new">Add the first one</a>.{:else}Loading…{/if}
					</td>
				</tr>
			{/each}
		</tbody>
	</table>
</div>

<style>
	.name {
		font-weight: 600;
		text-decoration: none;
	}
	.repo {
		font-family: ui-monospace, monospace;
		font-size: 0.8rem;
		word-break: break-all;
	}
	.retry {
		margin-left: 0.4rem;
		padding: 0.1rem 0.5rem;
		font-size: 0.75rem;
	}
	.actions {
		text-align: right;
	}
	.actions .button {
		padding: 0.35rem 0.5rem;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
</style>
