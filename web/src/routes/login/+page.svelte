<script lang="ts">
	import { goto } from '$app/navigation';
	import { api } from '#lib/api.ts';
	import { session } from '#lib/session.svelte.ts';

	let mode = $state<'login' | 'register'>('login');
	let email = $state('');
	let name = $state('');
	let password = $state('');
	let error = $state('');
	let busy = $state(false);

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			const auth =
				mode === 'login'
					? await api.login(email, password)
					: await api.register(email, name, password);
			session.set(auth);
			goto('/');
		} catch (err) {
			error = err instanceof Error ? err.message : String(err);
		} finally {
			busy = false;
		}
	}
</script>

<form class="card" onsubmit={submit}>
	<h1>{mode === 'login' ? 'Sign in' : 'Create account'}</h1>
	<input type="email" placeholder="Email" bind:value={email} required />
	{#if mode === 'register'}
		<input placeholder="Name" bind:value={name} required />
	{/if}
	<input type="password" placeholder="Password" bind:value={password} required minlength="8" />
	{#if error}<p class="error">{error}</p>{/if}
	<button class="primary" disabled={busy}>{mode === 'login' ? 'Sign in' : 'Register'}</button>
	<button type="button" onclick={() => (mode = mode === 'login' ? 'register' : 'login')}>
		{mode === 'login' ? 'Need an account?' : 'Have an account?'}
	</button>
</form>

<style>
	form {
		max-width: 360px;
		margin: 4rem auto;
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
	}
	h1 {
		margin: 0 0 0.5rem;
	}
</style>
