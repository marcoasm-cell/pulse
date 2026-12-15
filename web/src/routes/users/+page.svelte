<script lang="ts">
	import { api, type User } from '#lib/api.ts';
	import { initials, message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import { session } from '#lib/session.svelte.ts';

	let users = $state<User[]>([]);
	let loaded = $state(false);
	let error = $state('');

	$effect(() => {
		api.users().then(
			(u) => {
				users = u;
				loaded = true;
			},
			(err) => (error = message(err))
		);
	});

	// Out of this organization (and its projects); their account is kept.
	async function remove(u: User) {
		if (!confirm(`Remove ${u.name} from ${session.user?.organization?.name ?? 'this organization'}?`)) return;
		error = '';
		try {
			await api.removeUser(u.id);
			users = users.filter((x) => x.id !== u.id);
		} catch (err) {
			error = message(err);
		}
	}
</script>

<div class="page-head">
	<div>
		<h1>Users</h1>
		<p class="muted">
			Everyone in {session.user?.organization?.name ?? 'this organization'}. Members only see the projects
			they're assigned to.
		</p>
	</div>
	<a class="button primary" href="/users/new"><Icon name="plus" size={16} /> Add user</a>
</div>

{#if error}<p class="error">{error}</p>{/if}

<div class="card table-card">
	<table>
		<thead>
			<tr>
				<th>Name</th>
				<th>Email</th>
				<th>Role</th>
				<th>Joined</th>
				<th></th>
			</tr>
		</thead>
		<tbody>
			{#each users as u (u.id)}
				<tr>
					<td>
						<span class="who">
							<span class="avatar">{initials(u.name)}</span>
							<strong>{u.name}</strong>
							{#if u.id === session.user?.id}<span class="muted">(you)</span>{/if}
						</span>
					</td>
					<td class="muted">{u.email}</td>
					<td><span class="role" class:admin={u.admin}>{u.admin ? 'Admin' : 'Member'}</span></td>
					<td class="muted">{timeAgo(u.created_at)}</td>
					<td class="actions">
						<a class="button" href="/users/{u.id}/edit" title="Edit"><Icon name="edit" size={14} /></a>
						{#if u.id !== session.user?.id}
							<button title="Remove from the organization" onclick={() => remove(u)}>
								<Icon name="trash" size={14} />
							</button>
						{/if}
					</td>
				</tr>
			{:else}
				<tr><td colspan="5" class="muted empty">{loaded ? 'No users.' : 'Loading…'}</td></tr>
			{/each}
		</tbody>
	</table>
</div>

<style>
	.who {
		display: flex;
		align-items: center;
		gap: 0.6rem;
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
	}
	.actions .button,
	.actions button {
		padding: 0.35rem 0.5rem;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
</style>
