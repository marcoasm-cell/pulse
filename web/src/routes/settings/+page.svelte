<script lang="ts">
	import {
		api,
		type GitHost,
		type Integration,
		type ModelInfo,
		type Provider,
		type Settings,
		type SettingsInput
	} from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import AddGitHost from '#lib/AddGitHost.svelte';
	import { forgetModels } from '#lib/AgentPicker.svelte';
	import { gitHostService } from '#lib/gitHosts.ts';
	import IntegrationCard from '#lib/IntegrationCard.svelte';
	import { session } from '#lib/session.svelte.ts';
	import { trackers } from '#lib/trackers.ts';

	// Git hosts and trackers are connected per organization.
	const orgName = $derived(session.user?.organization?.name ?? 'this organization');

	const providers: { id: Provider; name: string; hint: string }[] = [
		{ id: 'claude_code', name: 'Claude Code', hint: 'Anthropic API key or Claude OAuth token' },
		{ id: 'gemini', name: 'Gemini CLI', hint: 'Gemini API key' }
	];

	let settings = $state<Settings | null>(null);
	let form = $state({ provider: 'claude_code' as Provider, model: '', token: '' });
	let clearToken = $state(false);
	let busy = $state(false);
	let saved = $state(false);
	let error = $state('');
	let integrations = $state<Integration[]>([]);
	let hosts = $state<GitHost[]>([]);

	// The suggested models of each provider, as edited; a provider in `resetModels`
	// goes back to the default list when saved.
	let modelLists = $state<Record<Provider, ModelInfo[]>>({ claude_code: [], gemini: [] });
	let resetModels = $state<Provider[]>([]);

	function fill(s: Settings) {
		settings = s;
		form = { provider: s.provider, model: s.model ?? '', token: '' };
		clearToken = false;
		modelLists = {
			claude_code: s.models.claude_code.map((m) => ({ ...m })),
			gemini: s.models.gemini.map((m) => ({ ...m }))
		};
		resetModels = [];
	}

	function addModel() {
		modelLists[form.provider].push({ id: '', name: '' });
		resetModels = resetModels.filter((p) => p !== form.provider);
		saved = false;
	}

	function removeModel(i: number) {
		modelLists[form.provider].splice(i, 1);
		resetModels = resetModels.filter((p) => p !== form.provider);
		saved = false;
	}

	function restoreModels() {
		if (!resetModels.includes(form.provider)) resetModels = [...resetModels, form.provider];
		saved = false;
	}

	// Only the lists that changed are sent, so the others keep following the defaults.
	function changedModels(): SettingsInput['models'] | undefined {
		if (!settings) return undefined;
		const changes: NonNullable<SettingsInput['models']> = {};
		for (const p of Object.keys(modelLists) as Provider[]) {
			const list = modelLists[p]
				.map((m) => ({ id: m.id.trim(), name: m.name.trim() || m.id.trim() }))
				.filter((m) => m.id);
			if (resetModels.includes(p)) changes[p] = null;
			else if (JSON.stringify(list) !== JSON.stringify(settings.models[p])) changes[p] = list;
		}
		return Object.keys(changes).length ? changes : undefined;
	}

	$effect(() => {
		api.settings().then(fill, (err) => (error = message(err)));
		api.integrations().then((list) => (integrations = list), (err) => (error = message(err)));
		api.gitHosts().then((list) => (hosts = list), (err) => (error = message(err)));
	});

	// Suggestions for the chosen provider's model; any other can still be typed.
	const suggestions = $derived(modelLists[form.provider].filter((m) => m.id.trim()));

	function updateIntegration(source: Integration['source'], i: Integration | null) {
		integrations = [...integrations.filter((x) => x.source !== source), ...(i ? [i] : [])];
	}

	// Replaces (or with null removes) a connection; kept sorted by name.
	function updateHost(id: number, h: GitHost | null) {
		hosts = [...hosts.filter((x) => x.id !== id), ...(h ? [h] : [])].sort((a, b) =>
			a.name.localeCompare(b.name, undefined, { sensitivity: 'base' })
		);
	}

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		saved = false;
		error = '';
		// The token is only sent when replaced or cleared; empty keeps the stored one.
		const body: SettingsInput = { provider: form.provider, model: form.model };
		if (clearToken) body.clear_token = true;
		else if (form.token) body.token = form.token;
		const models = changedModels();
		if (models) body.models = models;
		try {
			fill(await api.updateSettings(body));
			if (models) forgetModels();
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
		<p class="muted">Defaults for the runs you queue, the credentials they run with, and where your tasks come from.</p>
	</div>
</div>

{#if settings}
	<form onsubmit={save} oninput={() => (saved = false)}>
		<section class="card">
			<h2>AI provider</h2>
			<p class="muted">Used for new runs unless a run picks another one.</p>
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
				<input bind:value={form.model} list="model-suggestions" placeholder="Provider default" />
				<datalist id="model-suggestions">
					<!-- Not keyed by id: while one is typed it can be the same as another's. -->
					{#each suggestions as m}<option value={m.id}>{m.name}</option>{/each}
				</datalist>
				<span class="muted hint">Optional, e.g. claude-sonnet-5-5. Empty uses the CLI's default.</span>
			</label>
			<div class="models">
				<div class="row models-head">
					<span class="label">Suggested models</span>
					<span class="muted hint">
						Offered in the model pickers for {providers.find((p) => p.id === form.provider)?.name}; any
						other can still be typed.
					</span>
				</div>
				{#if resetModels.includes(form.provider)}
					<p class="muted hint">The default list will be restored when you save.</p>
				{:else}
					<ul>
						{#each modelLists[form.provider] as m, i (i)}
							<li>
								<input bind:value={m.id} placeholder="Model id, e.g. claude-sonnet-5-5" aria-label="Model id" />
								<input bind:value={m.name} placeholder="Display name (optional)" aria-label="Display name" />
								<button
									type="button"
									class="remove"
									onclick={() => removeModel(i)}
									aria-label="Remove {m.name || m.id || 'model'}"
									title="Remove">×</button
								>
							</li>
						{:else}
							<li class="muted hint">No suggested models.</li>
						{/each}
					</ul>
				{/if}
				<div class="row">
					<button type="button" onclick={addModel}>+ Add model</button>
					<button type="button" class="link" onclick={restoreModels}>Restore defaults</button>
				</div>
			</div>
			<label>
				<span class="row">
					API token
					{#if settings.has_token}<span class="set">● saved</span>{:else}<span class="unset">not set</span>{/if}
				</span>
				<input
					type="password"
					bind:value={form.token}
					disabled={clearToken}
					placeholder={settings.has_token ? 'Enter a new token to replace it' : 'Paste your token'}
					autocomplete="off"
				/>
			</label>
			{#if settings.has_token}
				<label class="check"><input type="checkbox" bind:checked={clearToken} /> Remove the saved token</label>
			{/if}
		</section>


		{#if error}<p class="error">{error}</p>{/if}
		<div class="buttons">
			{#if saved}<span class="ok">✓ Settings saved</span>{/if}
			<button class="primary" disabled={busy}>Save settings</button>
		</div>
	</form>

	<section class="card connections">
		<h2>Git hosts</h2>
		<p class="muted">
			Tokens for HTTPS repositories, with push access: github.com, gitlab.com and your own servers. Connect
			several for the same host to use different accounts; each project picks one on its repository's host, so
			a token is never sent to another host. SSH URLs use the server's keys instead. These are for the
			projects in <strong>{orgName}</strong>; each of your organizations has its own.
		</p>
		<ul>
			{#each hosts as h (h.id)}
				<IntegrationCard
					service={gitHostService(h.source)}
					connection={h}
					connect={(body) => api.updateGitHost(h.id, body)}
					disconnect={() => api.disconnectGitHost(h.id)}
					named
					disconnectWarning="Projects still using it have to be linked to another git host first."
					onchange={(c) => updateHost(h.id, c)}
				/>
			{:else}
				<li class="muted empty">No git hosts connected.</li>
			{/each}
		</ul>
		<AddGitHost onadd={(h) => updateHost(h.id, h)} />
	</section>

	<section class="card connections">
		<h2>Task trackers</h2>
		<p class="muted">
			Connect the trackers you work in to see the tasks assigned to you on the Tasks page. Credentials are
			checked when you save them, and kept for <strong>{orgName}</strong> only.
		</p>
		<ul>
			{#each trackers as t (t.source)}
				<IntegrationCard
					service={t}
					connection={integrations.find((i) => i.source === t.source)}
					connect={(body) => api.connectIntegration(t.source, body)}
					disconnect={() => api.disconnectIntegration(t.source)}
					disconnectWarning="Its tasks will no longer be loaded."
					onchange={(i) => updateIntegration(t.source, i)}
				/>
			{/each}
		</ul>
	</section>
{:else if error}
	<p class="error">{error}</p>
{/if}

<style>
	form,
	.connections {
		max-width: 40rem;
	}
	.connections {
		gap: 0;
	}
	.connections > p {
		margin: 0.4rem 0 0.25rem;
	}
	.connections .empty {
		list-style: none;
		padding: 0.85rem 0 0;
		font-size: 0.85rem;
	}
	.connections ul {
		margin: 0;
		padding: 0;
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
	.models {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.models-head {
		flex-wrap: wrap;
	}
	.models .label {
		font-size: 0.85rem;
		font-weight: 600;
	}
	.models ul {
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
		margin: 0;
		padding: 0;
		list-style: none;
	}
	.models li {
		display: grid;
		grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) auto;
		gap: 0.4rem;
		align-items: center;
	}
	.models li.hint {
		display: block;
	}
	.remove {
		padding: 0.3rem 0.6rem;
		line-height: 1;
	}
	.link {
		background: none;
		border: none;
		color: var(--muted);
		text-decoration: underline;
		padding: 0;
	}
	@media (max-width: 640px) {
		.models li {
			grid-template-columns: minmax(0, 1fr) auto;
		}
		.models li input:nth-child(2) {
			grid-column: 1;
			grid-row: 2;
		}
		.models li .remove {
			grid-row: 1 / span 2;
		}
	}
	.ok {
		color: var(--ok);
		font-size: 0.85rem;
		font-weight: 600;
	}
</style>
