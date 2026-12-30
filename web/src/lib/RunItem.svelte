<script lang="ts">
	import { api, type AgentRun, type Provider, type RunDiff } from './api';
	import AgentPicker from './AgentPicker.svelte';
	import { duration, firstLine, message, timeAgo } from './format';
	import Icon from './Icon.svelte';
	import PromptInput, { type PromptImage } from './PromptInput.svelte';
	import RunChanges from './RunChanges.svelte';
	import StatusBadge from './StatusBadge.svelte';

	let {
		run,
		onchange,
		inChat = false
	}: {
		run: AgentRun;
		onchange: () => void;
		// Shown in the chat it was started from, which is where it's continued.
		inChat?: boolean;
	} = $props();

	let open = $state(false);
	// The inline prompt for a follow-up run that continues this one.
	let continuing = $state(false);
	let followUp = $state('');
	let followUpImages = $state<PromptImage[]>([]);
	let followUpProvider = $state<Provider | ''>('');
	let followUpModel = $state('');
	// Editing a queued run's prompt and model.
	let editing = $state(false);
	let editPrompt = $state('');
	let editModel = $state('');
	let busy = $state(false);
	let error = $state('');

	// The images attached to its prompt, loaded when the details are opened.
	let imageUrls = $state<string[]>([]);
	// A primitive, so the periodic refreshes (new `run` objects) don't reload them.
	const imageCount = $derived(open ? run.image_count : 0);
	const runId = $derived(run.id);
	$effect(() => {
		const id = runId;
		if (!imageCount) return;
		let urls: string[] = [];
		let gone = false;
		Promise.all(Array.from({ length: imageCount }, (_, i) => api.runImage(id, i)))
			.then((loaded) => {
				urls = loaded;
				if (gone) urls.forEach((u) => URL.revokeObjectURL(u));
				else imageUrls = loaded;
			})
			.catch((err) => (error = message(err)));
		return () => {
			gone = true;
			urls.forEach((u) => URL.revokeObjectURL(u));
			imageUrls = [];
		};
	});

	const pending = $derived(run.status === 'queued' || run.status === 'running');
	// Command runs (one of the project's commands), terminal sessions and
	// promotions aren't reviewed or continued.
	const isCommand = $derived(run.kind !== 'agent');
	const reviewable = $derived(!isCommand && (run.status === 'completed' || run.status === 'failed'));
	// Its changes aren't on dev until someone approves them.
	const held = $derived(run.status === 'held');

	async function act(fn: () => Promise<unknown>) {
		busy = true;
		error = '';
		try {
			await fn();
			onchange();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	function sendFollowUp() {
		const prompt = followUp.trim();
		if (!prompt) return;
		act(async () => {
			await api.createRun({
				project_id: run.project_id,
				prompt,
				parent_run_id: run.id,
				task_id: run.task_id ?? undefined,
				images: followUpImages,
				provider: followUpProvider || undefined,
				model: followUpModel.trim() || undefined
			});
			followUp = '';
			followUpImages = [];
			continuing = false;
		});
	}

	// Only agent runs that haven't started can be edited (see the API).
	const editable = $derived(run.kind === 'agent' && run.status === 'queued');
	$effect(() => {
		if (!editable) editing = false;
	});

	function startEdit() {
		editPrompt = run.prompt;
		editModel = run.model ?? '';
		editing = true;
	}

	function saveEdit() {
		const prompt = editPrompt.trim();
		if (!prompt) return;
		act(async () => {
			await api.updateRun(run.id, { prompt, model: editModel.trim() || null });
			editing = false;
		});
	}

	// What it changed, on the card itself where it's continued (the chat) or
	// has to be approved; the details have the diffs. Loaded again only when its
	// commit changes, not on every refresh.
	let changes = $state<RunDiff | null>(null);
	const changesKey = $derived((inChat || held) && run.commit_sha ? `${run.id}:${run.commit_sha}` : '');
	$effect(() => {
		const key = changesKey;
		changes = null;
		if (!key) return;
		let gone = false;
		// From the key: reading `run` would load it again on every refresh.
		api.runDiff(Number(key.split(':')[0])).then(
			(d) => {
				if (!gone) changes = d;
			},
			// Not worth an error on the card: the details say what went wrong.
			() => {}
		);
		return () => {
			gone = true;
		};
	});
	const SHOWN_FILES = 6;
</script>

<li class="run {run.status}">
	<div class="row">
		<button class="title" onclick={() => (open = !open)} aria-expanded={open}>
			<span class="chevron" class:open><Icon name="chevron" size={14} /></span>
			<span class="id">#{run.id}</span>
			{#if isCommand}
				<span class="text"
					><code class="command"
						>{run.kind === 'terminal'
							? 'terminal session'
							: run.kind === 'prepare'
								? 'prepare the project'
							: run.kind === 'promote'
								? `promote ${run.source_branch} → ${run.target_branch}`
								: `$ ${run.command_name}`}</code
					></span
				>
			{:else}
				<span class="text">{firstLine(run.prompt)}</span>
			{/if}
		</button>
		<span class="meta muted">
			{#if run.status === 'running'}
				running {duration(run.started_at, null)}
			{:else if run.finished_at}
				{timeAgo(run.finished_at)}
			{:else}
				{timeAgo(run.created_at)}
			{/if}
		</span>
		{#if run.commit_sha}<code>{run.commit_sha.slice(0, 7)}</code>{/if}
		<StatusBadge status={run.status} />
		<div class="actions">
			{#if editable}
				<button
					disabled={busy}
					title="Change its prompt or model before it starts"
					aria-expanded={editing}
					onclick={() => (editing ? (editing = false) : startEdit())}
				>
					<Icon name="edit" size={14} /> Edit
				</button>
			{/if}
			{#if pending}
				<button disabled={busy} onclick={() => act(() => api.cancelRun(run.id))}>
					<Icon name="stop" size={14} /> Cancel
				</button>
			{/if}
			{#if held}
				<button
					class="ok"
					disabled={busy}
					title="Push its changes to dev"
					onclick={() => act(() => api.reviewRun(run.id, 'reviewed'))}
				>
					<Icon name="check" size={14} /> Approve
				</button>
				<button
					class="danger"
					disabled={busy}
					title="Throw its changes away"
					onclick={() => {
						if (confirm(`Discard the changes of run #${run.id}? They can't be recovered.`))
							act(() => api.reviewRun(run.id, 'rejected'));
					}}
				>
					<Icon name="x" size={14} /> Discard
				</button>
			{/if}
			{#if reviewable}
				<button
					class="ok"
					disabled={busy}
					title="Mark as reviewed"
					onclick={() => act(() => api.reviewRun(run.id, 'reviewed'))}
				>
					<Icon name="check" size={14} /> Review
				</button>
				<button
					class="danger"
					disabled={busy}
					title="Reject"
					onclick={() => act(() => api.reviewRun(run.id, 'rejected'))}
				>
					<Icon name="x" size={14} /> Reject
				</button>
			{/if}
			{#if !pending && !isCommand && !inChat}
				<button
					title={run.session_id
						? 'Send another prompt in the same conversation'
						: 'Start a run with this one as context'}
					aria-expanded={continuing}
					onclick={() => (continuing = !continuing)}
				>
					<Icon name="reply" size={14} /> Continue
				</button>
			{/if}
		</div>
	</div>
	{#if held}
		<div class="held-note">
			<strong>Not on dev yet: check the changes, then approve or discard them.</strong>
			<ul>
				{#each run.held_reasons as reason (reason)}<li>{reason}</li>{/each}
			</ul>
		</div>
	{/if}
	{#if changes && changes.files.length}
		<div class="changed">
			<button class="changed-head" onclick={() => (open = true)} title="Show the diffs">
				<strong>{changes.files.length} {changes.files.length === 1 ? 'file' : 'files'} changed</strong>
				<span class="add">+{changes.additions}</span>
				<span class="del">−{changes.deletions}</span>
			</button>
			<ul>
				{#each changes.files.slice(0, SHOWN_FILES) as file (file.path)}
					<li>
						<span class="path">{file.path}</span>
						<span class="add">+{file.additions}</span>
						<span class="del">−{file.deletions}</span>
					</li>
				{/each}
				{#if changes.files.length > SHOWN_FILES}
					<li class="muted">and {changes.files.length - SHOWN_FILES} more</li>
				{/if}
			</ul>
		</div>
	{/if}
	{#if error}<p class="error">{error}</p>{/if}
	{#if editing}
		<div class="continue fade-up">
			<PromptInput
				bind:value={editPrompt}
				label="Prompt of #{run.id}"
				autofocus
				allowImages={false}
				submitLabel="Save"
				icon="check"
				{busy}
				note="It hasn't started yet: the changes apply when it does."
				onsubmit={saveEdit}
				oncancel={() => (editing = false)}
			>
				{#snippet controls()}
					<AgentPicker bind:model={editModel} modelOnly inherited={{ provider: run.provider, model: null }} />
				{/snippet}
			</PromptInput>
		</div>
	{/if}
	{#if continuing}
		<div class="continue fade-up">
			<PromptInput
				bind:value={followUp}
				bind:images={followUpImages}
				placeholder="Next prompt for #{run.id}…"
				label="Next prompt"
				autofocus
				draftKey="continue-{run.id}"
				{busy}
				note={run.session_id
					? 'It goes on from where this run left off, in the same conversation, then pushes to dev like any run.'
					: 'A new run with this one as context; it pushes to dev like any run.'}
				onsubmit={sendFollowUp}
				oncancel={() => (continuing = false)}
			>
				{#snippet controls()}
					<AgentPicker
						bind:provider={followUpProvider}
						bind:model={followUpModel}
						inherited={{ provider: run.provider, model: run.model }}
					/>
				{/snippet}
			</PromptInput>
		</div>
	{/if}
	{#if open}
		<div class="details fade-up">
			<pre>{run.prompt}</pre>
			{#if imageUrls.length}
				<div class="images">
					{#each imageUrls as url, i (url)}
						<a href={url} target="_blank" rel="noreferrer"
							><img src={url} alt="Image {i + 1} attached to #{run.id}" /></a
						>
					{/each}
				</div>
			{/if}
			{#if run.result}<pre>{run.result}</pre>{/if}
			{#if run.error}<pre class="error">{run.error}</pre>{/if}
			{#if run.commit_sha}<RunChanges runId={run.id} projectId={run.project_id} />{/if}
			<p class="muted">
				{isCommand ? run.kind : run.provider}{run.model ? ` · ${run.model}` : ''} · created {new Date(
					run.created_at
				).toLocaleString()}
				{#if run.started_at}· took {duration(run.started_at, run.finished_at)}{/if}
				{#if run.parent_run_id}· continues #{run.parent_run_id}{/if}
			</p>
		</div>
	{/if}
</li>

<style>
	.command {
		font-size: 0.85em;
	}
	.run {
		list-style: none;
		padding: 0.6rem 0.9rem;
		border-left: 3px solid transparent;
		transition: background 0.15s;
	}
	.run:not(:first-child) {
		border-top: 1px solid var(--border);
	}
	.run:hover {
		background: color-mix(in srgb, var(--muted-bg) 50%, transparent);
	}
	.running {
		border-left-color: var(--info);
		animation: glow 2s ease-in-out infinite;
	}
	.completed {
		border-left-color: var(--ok);
	}
	.failed {
		border-left-color: var(--err);
	}
	.held {
		border-left-color: var(--warn);
	}
	.held-note {
		margin: 0.5rem 0 0 1.4rem;
		padding: 0.5rem 0.75rem;
		border-radius: 6px;
		background: var(--warn-bg);
		color: var(--warn);
		font-size: 0.85rem;
		overflow-wrap: anywhere;
	}
	.held-note ul {
		margin: 0.25rem 0 0;
		padding-left: 1.2rem;
	}
	@keyframes glow {
		50% {
			background: color-mix(in srgb, var(--info-bg) 45%, transparent);
		}
	}
	.row {
		display: flex;
		align-items: center;
		gap: 0.75rem;
		flex-wrap: wrap;
	}
	.title {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		flex: 1 1 16rem;
		min-width: 0;
		border: none;
		background: none;
		padding: 0;
		text-align: left;
	}
	.title:hover .text {
		color: var(--accent);
	}
	.chevron {
		display: inline-flex;
		color: var(--muted);
		transition: transform 0.2s;
	}
	.chevron.open {
		transform: rotate(90deg);
	}
	.id {
		color: var(--muted);
		font-variant-numeric: tabular-nums;
	}
	.text {
		font-weight: 600;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		transition: color 0.15s;
	}
	.meta {
		font-size: 0.8rem;
		font-variant-numeric: tabular-nums;
	}
	code {
		font-size: 0.8rem;
		color: var(--muted);
	}
	.actions {
		display: flex;
		gap: 0.4rem;
	}
	.actions button {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		padding: 0.25rem 0.6rem;
		font-size: 0.8rem;
	}
	.actions .ok {
		color: var(--ok);
	}
	.actions .ok:not(:disabled):hover {
		border-color: var(--ok);
		background: var(--ok-bg);
	}
	.details,
	.continue {
		margin: 0.5rem 0 0 1.4rem;
	}
	.changed {
		margin: 0.5rem 0 0 1.4rem;
		padding: 0.45rem 0.7rem;
		border: 1px solid var(--border);
		border-radius: 8px;
		font-size: 0.8rem;
	}
	.changed-head {
		display: flex;
		align-items: baseline;
		gap: 0.5rem;
		padding: 0;
		border: none;
		background: none;
		font-size: inherit;
		text-align: left;
	}
	.changed-head:hover strong {
		color: var(--accent);
	}
	.changed ul {
		margin: 0.3rem 0 0;
		padding: 0;
		list-style: none;
	}
	.changed li {
		display: flex;
		gap: 0.5rem;
		min-width: 0;
	}
	.changed .path {
		flex: 0 1 auto;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
		font-size: 0.75rem;
	}
	.add {
		color: var(--ok);
		font-variant-numeric: tabular-nums;
	}
	.del {
		color: var(--err);
		font-variant-numeric: tabular-nums;
	}
	.details p {
		font-size: 0.8rem;
	}
	.images {
		display: flex;
		gap: 0.5rem;
		flex-wrap: wrap;
		margin: 0.5rem 0;
	}
	.images img {
		display: block;
		max-width: 12rem;
		max-height: 8rem;
		border: 1px solid var(--border);
		border-radius: 6px;
	}
</style>
