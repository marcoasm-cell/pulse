<script lang="ts">
	import { goto } from '$app/navigation';
	import { api, type UserInput } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import UserForm from '#lib/UserForm.svelte';

	let busy = $state(false);
	let error = $state('');

	async function create(u: UserInput) {
		busy = true;
		error = '';
		try {
			await api.createUser(u);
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
		<h1>New user</h1>
	</div>
</div>

{#if error}<p class="error">{error}</p>{/if}
<UserForm value={{ name: '', email: '', admin: false }} {busy} onsubmit={create} />
