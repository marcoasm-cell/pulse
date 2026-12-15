<script lang="ts">
	import { goto } from '$app/navigation';
	import { api } from '#lib/api.ts';
	import {
		checkServer,
		isApp,
		isUnencrypted,
		normalizeServerUrl,
		serverUrl,
		setServerUrl
	} from '#lib/backend.ts';
	import { session } from '#lib/session.svelte.ts';

	// Only in the desktop/mobile app: in the browser the server is the site itself.
	let server = $state(serverUrl());
	// Shown as you type, before the address is checked.
	const unencrypted = $derived.by(() => {
		try {
			return isUnencrypted(normalizeServerUrl(server));
		} catch {
			return false;
		}
	});

	let mode = $state<'login' | 'register'>('login');
	let email = $state('');
	let name = $state('');
	// The organization a new account starts in (their name without one).
	let organization = $state('');
	let password = $state('');
	let error = $state('');
	let busy = $state(false);

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			if (isApp) {
				const url = normalizeServerUrl(server);
				server = url;
				await checkServer(url);
				setServerUrl(url);
			}
			const auth =
				mode === 'login'
					? await api.login(email, password)
					: await api.register(email, name, password, organization.trim() || undefined);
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
	{#if isApp}
		<label class="server">
			<span class="muted">Server</span>
			<input
				type="text"
				inputmode="url"
				autocapitalize="off"
				autocomplete="url"
				spellcheck="false"
				placeholder="pulse.company.com or 192.168.1.50:8080"
				bind:value={server}
				required
			/>
			{#if unencrypted}
				<span class="muted hint">Unencrypted connection: use it only on a network you trust.</span>
			{/if}
		</label>
	{/if}
	<input type="email" placeholder="Email" bind:value={email} required />
	{#if mode === 'register'}
		<input placeholder="Name" bind:value={name} required />
		<input placeholder="Organization (optional)" bind:value={organization} maxlength="100" />
	{/if}
	<input type="password" placeholder="Password" bind:value={password} required minlength="6" />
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
	.server {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
	}
	.hint {
		font-size: 0.85em;
	}
</style>
