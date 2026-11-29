<script lang="ts" generics="C extends Connection">
	// A connection card (task tracker, git host): connect, edit or disconnect.
	import { message } from './format';
	import type { Connection, ConnectionInput, Service } from './trackers';

	let {
		service,
		connection,
		connect,
		disconnect,
		disconnectWarning,
		named = false,
		onchange
	}: {
		service: Service;
		connection: C | undefined;
		// Saves the form (credentials are checked first) and returns the connection.
		connect: (body: ConnectionInput) => Promise<C>;
		disconnect: () => Promise<void>;
		// Shown in the confirmation before disconnecting.
		disconnectWarning: string;
		// Shows and edits the connection's own name (git hosts).
		named?: boolean;
		onchange: (c: C | null) => void;
	} = $props();

	let editing = $state(false);
	let form = $state({ name: '', base_url: '', username: '', token: '' });
	let busy = $state(false);
	let error = $state('');

	function edit() {
		form = {
			name: connection?.name ?? '',
			base_url: connection?.base_url ?? '',
			username: connection?.username ?? '',
			token: ''
		};
		error = '';
		editing = true;
	}

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		// An empty token keeps the saved one.
		const body: ConnectionInput = {};
		if (named) body.name = form.name;
		if (service.baseUrl) body.base_url = form.base_url;
		if (service.username) body.username = form.username;
		if (form.token) body.token = form.token;
		try {
			onchange(await connect(body));
			editing = false;
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	async function remove() {
		const what = named && connection?.name ? connection.name : service.name;
		if (!confirm(`Disconnect ${what}? ${disconnectWarning}`)) return;
		busy = true;
		try {
			await disconnect();
			onchange(null);
			editing = false;
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

<li class="card-row">
	<div class="row">
		<div class="who">
			<strong>{named && connection?.name ? connection.name : service.name}</strong>
			{#if connection}
				<span class="set">● connected{connection.account ? ` as ${connection.account}` : ''}</span>
				{#if connection.host}
					<span class="muted host">{named ? `${service.name} · ${connection.host}` : connection.host}</span>
				{/if}
			{:else}
				<span class="unset">not connected</span>
			{/if}
		</div>
		{#if !editing}
			<button type="button" onclick={edit}>{connection ? 'Edit' : 'Connect'}</button>
			{#if connection}
				<button type="button" class="danger" disabled={busy} onclick={remove}>Disconnect</button>
			{/if}
		{/if}
	</div>

	{#if editing}
		<form class="fade-up" onsubmit={save}>
			{#if named}
				<label>Name <input bind:value={form.name} required maxlength="100" autocomplete="off" /></label>
			{/if}
			{#if service.baseUrl}
				<label>
					{service.baseUrl.label}
					<input
						type="url"
						bind:value={form.base_url}
						placeholder={service.baseUrl.placeholder}
						required={service.baseUrl.required}
					/>
					{#if service.baseUrl.hint}<span class="muted hint">{service.baseUrl.hint}</span>{/if}
				</label>
			{/if}
			{#if service.username}
				<label>
					{service.username.label}
					<input
						bind:value={form.username}
						placeholder={service.username.placeholder}
						required={service.username.required}
						autocomplete="off"
					/>
					{#if service.username.hint}<span class="muted hint">{service.username.hint}</span>{/if}
				</label>
			{/if}
			<label>
				{service.token.label}
				<input
					type="password"
					bind:value={form.token}
					required={!connection}
					placeholder={connection ? 'Enter a new token to replace it' : 'Paste your token'}
					autocomplete="off"
				/>
				<span class="muted hint">{service.token.hint}</span>
			</label>
			{#if error}<p class="error">{error}</p>{/if}
			<div class="buttons">
				<button type="button" onclick={() => (editing = false)}>Cancel</button>
				<button class="primary" disabled={busy}>{busy ? 'Checking…' : 'Save'}</button>
			</div>
		</form>
	{:else if error}
		<p class="error">{error}</p>
	{/if}
</li>

<style>
	.card-row {
		list-style: none;
		padding: 0.85rem 0;
	}
	.card-row:not(:first-child) {
		border-top: 1px solid var(--border);
	}
	.row {
		display: flex;
		align-items: center;
		gap: 0.5rem;
	}
	.row button {
		padding: 0.3rem 0.75rem;
		font-size: 0.85rem;
	}
	.who {
		display: flex;
		align-items: center;
		flex-wrap: wrap;
		gap: 0.5rem;
		flex: 1;
		min-width: 0;
	}
	.host {
		font-size: 0.75rem;
	}
	.set,
	.unset {
		font-size: 0.7rem;
		font-weight: 600;
		padding: 0 0.45rem;
		border-radius: 999px;
	}
	.set {
		background: var(--ok-bg);
		color: var(--ok);
	}
	.unset {
		background: var(--muted-bg);
		color: var(--muted);
	}
	form {
		display: flex;
		flex-direction: column;
		gap: 0.85rem;
		margin-top: 0.85rem;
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
	.error {
		margin: 0.5rem 0 0;
	}
</style>
