<script lang="ts">
	import { api, type Provider, type Settings, type SettingsInput } from '#lib/api.ts';
	import { message } from '#lib/format.ts';

	const providers: { id: Provider; name: string; hint: string }[] = [
		{ id: 'claude_code', name: 'Claude Code', hint: 'Anthropic API key or Claude OAuth token' },
		{ id: 'gemini', name: 'Gemini CLI', hint: 'Gemini API key' }
	];

	let settings = $state<Settings | null>(null);
	let form = $state({ provider: 'claude_code' as Provider, model: '', token: '', git_username: '', git_token: '' });
	let clear = $state({ token: false, git_token: false });
	let busy = $state(false);
	let saved = $state(false);
	let error = $state('');

	function fill(s: Settings) {
		settings = s;
		form = { provider: s.provider, model: s.model ?? '', token: '', git_username: s.git_username ?? '', git_token: '' };
		clear = { token: false, git_token: false };
	}

	$effect(() => {
		api.settings().then(fill, (err) => (error = message(err)));
	});

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		saved = false;
		error = '';
		// Tokens are only sent when replaced or cleared; empty fields keep the stored ones.
		const body: SettingsInput = {
			provider: form.provider,
			model: form.model,
			git_username: form.git_username
		};
		if (clear.token) body.clear_token = true;
		else if (form.token) body.token = form.token;
		if (clear.git_token) body.clear_git_token = true;
		else if (form.git_token) body.git_token = form.git_token;
		try {
			fill(await api.updateSettings(body));
			saved = true;
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

<div class="page-head">
	<div>
		<h1>Settings</h1>
		<p class="muted">Defaults for the tasks you queue, and the credentials they run with.</p>
	</div>
</div>

{#if settings}
	<form onsubmit={save} oninput={() => (saved = false)}>
		<section class="card">
			<h2>AI provider</h2>
			<p class="muted">Used for new tasks unless a task picks another one.</p>
			<div class="providers" role="radiogroup">
				{#each providers as p (p.id)}
					<label class="provider" class:on={form.provider === p.id}>
						<input type="radio" name="provider" value={p.id} bind:group={form.provider} />
						<strong>{p.name}</strong>
						<span class="muted">{p.hint}</span>
					</label>
				{/each}
			</div>
			<label>
				Model
				<input bind:value={form.model} placeholder="Provider default" />
				<span class="muted hint">Optional, e.g. claude-sonnet-5-5. Empty uses the CLI's default.</span>
			</label>
			<label>
				<span class="row">
					API token
					{#if settings.has_token}<span class="set">● saved</span>{:else}<span class="unset">not set</span>{/if}
				</span>
				<input
					type="password"
					bind:value={form.token}
					disabled={clear.token}
					placeholder={settings.has_token ? 'Enter a new token to replace it' : 'Paste your token'}
					autocomplete="off"
				/>
			</label>
			{#if settings.has_token}
				<label class="check"><input type="checkbox" bind:checked={clear.token} /> Remove the saved token</label>
			{/if}
		</section>

		<section class="card">
			<h2>Git access</h2>
			<p class="muted">
				For HTTPS repositories: a personal access token with push access. SSH URLs use the server's keys.
			</p>
			<label>
				Username
				<input bind:value={form.git_username} placeholder="x-access-token" autocomplete="off" />
				<span class="muted hint">Empty uses x-access-token, which works for GitHub.</span>
			</label>
			<label>
				<span class="row">
					Access token
					{#if settings.has_git_token}<span class="set">● saved</span>{:else}<span class="unset">not set</span>{/if}
				</span>
				<input
					type="password"
					bind:value={form.git_token}
					disabled={clear.git_token}
					placeholder={settings.has_git_token ? 'Enter a new token to replace it' : 'Paste your token'}
					autocomplete="off"
				/>
			</label>
			{#if settings.has_git_token}
				<label class="check">
					<input type="checkbox" bind:checked={clear.git_token} /> Remove the saved token
				</label>
			{/if}
		</section>

		{#if error}<p class="error">{error}</p>{/if}
		<div class="buttons">
			{#if saved}<span class="ok">✓ Settings saved</span>{/if}
			<button class="primary" disabled={busy}>Save settings</button>
		</div>
	</form>
{:else if error}
	<p class="error">{error}</p>
{/if}

<style>
	form {
		max-width: 40rem;
	}
	section {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		padding: 1.5rem;
		margin-bottom: 1rem;
	}
	section > p {
		margin: -0.6rem 0 0;
		font-size: 0.85rem;
	}
	.providers {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(12rem, 1fr));
		gap: 0.75rem;
	}
	.provider {
		position: relative;
		gap: 0.15rem;
		padding: 0.85rem 1rem;
		border: 1px solid var(--border);
		border-radius: 8px;
		cursor: pointer;
		transition:
			border-color 0.15s,
			background 0.15s;
	}
	.provider:hover {
		border-color: var(--accent);
	}
	.provider.on {
		border-color: var(--accent);
		background: var(--accent-bg);
		box-shadow: 0 0 0 1px var(--accent);
	}
	.provider input {
		position: absolute;
		opacity: 0;
	}
	.provider strong {
		font-size: 0.95rem;
	}
	.provider span {
		font-size: 0.75rem;
		font-weight: 400;
	}
	.row {
		display: flex;
		align-items: center;
		gap: 0.5rem;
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
	.hint {
		font-size: 0.75rem;
		font-weight: 400;
	}
	.buttons {
		display: flex;
		align-items: center;
		justify-content: flex-end;
		gap: 0.75rem;
	}
	.ok {
		color: var(--ok);
		font-size: 0.85rem;
		font-weight: 600;
	}
</style>
