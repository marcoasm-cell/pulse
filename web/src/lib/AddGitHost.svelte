<script lang="ts">
	// "Add git host": picks the kind of host, its instance URL and a token.
	import { api, type GitHost, type GitHostInput, type GitHostSource } from './api';
	import { message } from './format';
	import { gitHosts, gitHostService } from './gitHosts';

	let { onadd }: { onadd: (h: GitHost) => void } = $props();

	let open = $state(false);
	let form = $state({ source: 'github' as GitHostSource, name: '', base_url: '', token: '' });
	let busy = $state(false);
	let error = $state('');
	const service = $derived(gitHostService(form.source));

	function start() {
		form = { source: 'github', name: '', base_url: '', token: '' };
		error = '';
		open = true;
	}

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		const body: GitHostInput = { name: form.name, token: form.token };
		if (form.base_url) body.base_url = form.base_url;
		try {
			onadd(await api.connectGitHost(form.source, body));
			open = false;
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}
</script>

{#if open}
	<form class="fade-up" onsubmit={save}>
		<div class="kinds" role="radiogroup" aria-label="Kind of host">
			{#each gitHosts as g (g.source)}
				<label class="kind" class:on={form.source === g.source}>
					<input type="radio" name="git-host-kind" value={g.source} bind:group={form.source} />
					{g.name}
				</label>
			{/each}
		</div>
		<label>
			Name
			<input bind:value={form.name} required maxlength="100" placeholder="Work {service.name}" autocomplete="off" />
			<span class="muted hint">How you'll pick it for a project, e.g. which account it is.</span>
		</label>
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
		<label>
			{service.token.label}
			<input type="password" bind:value={form.token} required placeholder="Paste your token" autocomplete="off" />
			<span class="muted hint">{service.token.hint}</span>
		</label>
		{#if error}<p class="error">{error}</p>{/if}
		<div class="buttons">
			<button type="button" onclick={() => (open = false)}>Cancel</button>
			<button class="primary" disabled={busy}>{busy ? 'Checking…' : 'Connect'}</button>
		</div>
	</form>
{:else}
	<div class="add"><button type="button" onclick={start}>+ Add git host</button></div>
{/if}

<style>
	form {
		display: flex;
		flex-direction: column;
		gap: 0.85rem;
		padding-top: 0.85rem;
		border-top: 1px solid var(--border);
	}
	.add {
		padding-top: 0.85rem;
	}
	.add button {
		padding: 0.3rem 0.75rem;
		font-size: 0.85rem;
	}
	.kinds {
		display: flex;
		flex-wrap: wrap;
		gap: 0.5rem;
	}
	.kind {
		position: relative;
		flex-direction: row;
		padding: 0.35rem 0.8rem;
		border: 1px solid var(--border);
		border-radius: 999px;
		font-size: 0.85rem;
		cursor: pointer;
	}
	.kind.on {
		border-color: var(--accent);
		background: var(--accent-bg);
		box-shadow: 0 0 0 1px var(--accent);
	}
	.kind input {
		position: absolute;
		opacity: 0;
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
		margin: 0;
	}
</style>
