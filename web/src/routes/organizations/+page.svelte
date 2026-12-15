<script lang="ts">
	import { api, type Organization } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import { session } from '#lib/session.svelte.ts';

	let organizations = $state<Organization[]>([]);
	let loaded = $state(false);
	let error = $state('');
	let busy = $state(false);

	let newName = $state('');
	// The organization being renamed, and its new name.
	let editing = $state<number | null>(null);
	let editName = $state('');

	const currentId = $derived(session.user?.organization?.id ?? null);

	$effect(() => {
		api.organizations().then(
			(o) => {
				organizations = o;
				loaded = true;
			},
			(err) => (error = message(err))
		);
	});

	// Keeps the user menu's list (from the session) in step with this page.
	async function refreshMe() {
		session.setUser(await api.me());
	}

	async function create(e: SubmitEvent) {
		e.preventDefault();
		const name = newName.trim();
		if (!name || busy) return;
		busy = true;
		error = '';
		try {
			organizations = [...organizations, await api.createOrganization(name)];
			newName = '';
			await refreshMe();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	function startRename(org: Organization) {
		editing = org.id;
		editName = org.name;
	}

	async function rename(e: SubmitEvent) {
		e.preventDefault();
		const name = editName.trim();
		if (editing === null || !name || busy) return;
		busy = true;
		error = '';
		try {
			const updated = await api.renameOrganization(editing, name);
			organizations = organizations.map((o) => (o.id === updated.id ? updated : o));
			editing = null;
			await refreshMe();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	// Switching reloads the app in the other organization.
	async function switchTo(id: number) {
		if (busy || id === currentId) return;
		busy = true;
		error = '';
		try {
			await session.switchOrganization(id);
		} catch (err) {
			error = message(err);
			busy = false;
		}
	}
</script>

<div class="page-head">
	<div>
		<h1>Organizations</h1>
		<p class="muted">
			Everything in Pulse belongs to an organization. You work in one at a time; its admins rename it and
			manage its users.
		</p>
	</div>
</div>

<form class="card new" onsubmit={create}>
	<label>
		New organization
		<input placeholder="Name" bind:value={newName} maxlength="100" disabled={busy} />
	</label>
	<button class="primary" disabled={busy || !newName.trim()}>
		<Icon name="plus" size={16} /> Create
	</button>
</form>

{#if error}<p class="error">{error}</p>{/if}

<div class="card table-card">
	<table>
		<thead>
			<tr>
				<th>Name</th>
				<th>Your role</th>
				<th></th>
			</tr>
		</thead>
		<tbody>
			{#each organizations as org (org.id)}
				<tr>
					<td>
						{#if editing === org.id}
							<form class="rename" onsubmit={rename}>
								<!-- svelte-ignore a11y_autofocus -->
								<input bind:value={editName} maxlength="100" disabled={busy} autofocus />
								<button class="primary" disabled={busy || !editName.trim()}>Save</button>
								<button type="button" disabled={busy} onclick={() => (editing = null)}>Cancel</button>
							</form>
						{:else}
							<span class="name">
								<Icon name="organization" size={16} />
								<strong>{org.name}</strong>
								{#if org.id === currentId}<span class="muted">(current)</span>{/if}
							</span>
						{/if}
					</td>
					<td><span class="role" class:admin={org.role === 'admin'}>{org.role === 'admin' ? 'Admin' : 'Member'}</span></td>
					<td class="actions">
						{#if org.id !== currentId}
							<button disabled={busy} onclick={() => switchTo(org.id)}>Switch</button>
						{/if}
						{#if org.role === 'admin' && editing !== org.id}
							<button title="Rename" disabled={busy} onclick={() => startRename(org)}>
								<Icon name="edit" size={14} />
							</button>
						{/if}
					</td>
				</tr>
			{:else}
				<tr><td colspan="3" class="muted empty">{loaded ? 'No organizations.' : 'Loading…'}</td></tr>
			{/each}
		</tbody>
	</table>
</div>

<style>
	.new {
		display: flex;
		align-items: flex-end;
		gap: 0.75rem;
		margin-bottom: 1rem;
	}
	.new label {
		flex: 1;
	}
	.new button {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}
	.name {
		display: flex;
		align-items: center;
		gap: 0.6rem;
	}
	.rename {
		display: flex;
		gap: 0.5rem;
	}
	.rename input {
		flex: 1;
		min-width: 0;
	}
	.role {
		font-size: 0.75rem;
		font-weight: 600;
		padding: 0.1rem 0.5rem;
		border-radius: 999px;
		background: var(--muted-bg);
		color: var(--muted);
	}
	.role.admin {
		background: var(--accent-bg);
		color: var(--accent);
	}
	.actions {
		text-align: right;
		white-space: nowrap;
	}
	.actions button {
		padding: 0.35rem 0.5rem;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
</style>
