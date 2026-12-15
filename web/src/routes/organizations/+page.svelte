<script lang="ts">
	import { api, type Organization } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import OrgLogo from '#lib/OrgLogo.svelte';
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
		const id = editing;
		if (id === null || !name || busy) return;
		await save(async () => {
			const updated = await api.renameOrganization(id, name);
			editing = null;
			return updated;
		});
	}

	// Logo files picked for an organization; the API takes them as data: URLs.
	const LOGO_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'];
	const MAX_LOGO_BYTES = 1024 * 1024;

	function readAsDataUrl(file: File) {
		return new Promise<string>((resolve, reject) => {
			const reader = new FileReader();
			reader.onload = () => resolve(reader.result as string);
			reader.onerror = () => reject(reader.error);
			reader.readAsDataURL(file);
		});
	}

	async function changeLogo(org: Organization, e: Event) {
		const input = e.currentTarget as HTMLInputElement;
		const file = input.files?.[0];
		input.value = '';
		if (!file || busy) return;
		error = '';
		if (!LOGO_TYPES.includes(file.type)) {
			error = 'The logo must be a PNG, JPEG, GIF or WebP image.';
			return;
		}
		if (file.size > MAX_LOGO_BYTES) {
			error = 'The logo can be at most 1 MB.';
			return;
		}
		await save(async () => api.setOrganizationLogo(org.id, await readAsDataUrl(file)));
	}

	async function removeLogo(org: Organization) {
		if (!confirm(`Remove the logo of ${org.name}?`)) return;
		await save(() => api.removeOrganizationLogo(org.id));
	}

	// Saves a change to an organization and puts the result in the list.
	async function save(fn: () => Promise<Organization>) {
		busy = true;
		error = '';
		try {
			const updated = await fn();
			organizations = organizations.map((o) => (o.id === updated.id ? updated : o));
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
			Everything in Pulse belongs to an organization. You work in one at a time; its admins rename it, set
			its logo and manage its users.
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
								<OrgLogo {org} size={28} />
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
							<label class="button upload" class:disabled={busy} title="Change the logo">
								<Icon name="attach" size={14} /> Logo
								<input
									type="file"
									accept={LOGO_TYPES.join(',')}
									disabled={busy}
									onchange={(e) => changeLogo(org, e)}
								/>
							</label>
							{#if org.logo_updated_at}
								<button title="Remove the logo" disabled={busy} onclick={() => removeLogo(org)}>
									<Icon name="x" size={14} />
								</button>
							{/if}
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
	/* A file picker that looks like the other buttons. */
	.upload {
		display: inline-flex;
		flex-direction: row;
		align-items: center;
		gap: 0.3rem;
		padding: 0.35rem 0.5rem;
		border: 1px solid var(--border);
		border-radius: 6px;
		background: var(--surface);
		font-size: 0.85rem;
		font-weight: 400;
		vertical-align: middle;
		cursor: pointer;
	}
	.upload:hover {
		border-color: var(--accent);
	}
	.upload.disabled {
		opacity: 0.6;
		pointer-events: none;
	}
	.upload input {
		display: none;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
</style>
