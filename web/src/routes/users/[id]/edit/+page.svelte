<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type User, type UserInput } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import { session } from '#lib/session.svelte.ts';
	import UserForm from '#lib/UserForm.svelte';

	const id = $derived(Number(page.params.id));

	let user = $state<User | null>(null);
	let busy = $state(false);
	let error = $state('');

	$effect(() => {
		api.user(id).then(
			(u) => (user = u),
			(err) => (error = message(err))
		);
	});

	async function save(u: UserInput) {
		busy = true;
		error = '';
		try {
			const updated = await api.updateUser(id, u);
			if (updated.id === session.user?.id) session.setUser(updated);
			goto('/users');
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

<div class="page-head">
	<div>
		<a href="/users">← Users</a>
		<h1>Edit user</h1>
	</div>
</div>

{#if error}<p class="error">{error}</p>{/if}
{#if user}
	{#key user.id}
		<UserForm value={user} editing {busy} onsubmit={save} />
	{/key}
{/if}
