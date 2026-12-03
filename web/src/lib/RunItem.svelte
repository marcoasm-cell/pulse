<script lang="ts">
	import { api, type AgentRun } from './api';
	import { duration, firstLine, message, timeAgo } from './format';
	import Icon from './Icon.svelte';
	import RunChanges from './RunChanges.svelte';
	import StatusBadge from './StatusBadge.svelte';

	let { run, onchange }: { run: AgentRun; onchange: () => void } = $props();

	let open = $state(false);
	// The inline prompt for a follow-up run that continues this one.
	let continuing = $state(false);
	let followUp = $state('');
	let busy = $state(false);
	let error = $state('');

	const pending = $derived(run.status === 'queued' || run.status === 'running');
	// Command runs (one of the project's commands), terminal sessions and
	// promotions aren't reviewed or continued.
	const isCommand = $derived(run.kind !== 'agent');
	const reviewable = $derived(!isCommand && (run.status === 'completed' || run.status === 'failed'));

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

	function sendFollowUp(e: SubmitEvent) {
		e.preventDefault();
		const prompt = followUp.trim();
		if (!prompt) return;
		act(async () => {
			await api.createRun({
				project_id: run.project_id,
				prompt,
				parent_run_id: run.id,
				task_id: run.task_id ?? undefined
			});
			followUp = '';
			continuing = false;
		});
	}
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
			{#if pending}
				<button disabled={busy} onclick={() => act(() => api.cancelRun(run.id))}>
					<Icon name="stop" size={14} /> Cancel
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
			{#if !pending && !isCommand}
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
	{#if error}<p class="error">{error}</p>{/if}
	{#if continuing}
		<form class="continue fade-up" onsubmit={sendFollowUp}>
			<!-- svelte-ignore a11y_autofocus -->
			<textarea
				rows="3"
				bind:value={followUp}
				placeholder="Next prompt for #{run.id}…"
				aria-label="Next prompt"
				autofocus
				onkeydown={(e) => {
					if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) e.currentTarget.form?.requestSubmit();
					if (e.key === 'Escape') continuing = false;
				}}
			></textarea>
			<div class="buttons">
				<button type="button" onclick={() => (continuing = false)}>Cancel</button>
				<button class="primary" disabled={busy || !followUp.trim()}>Queue run</button>
			</div>
		</form>
	{/if}
	{#if open}
		<div class="details fade-up">
			<pre>{run.prompt}</pre>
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
	.continue {
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	.continue textarea {
		width: 100%;
		box-sizing: border-box;
		resize: vertical;
	}
	.continue .buttons {
		display: flex;
		justify-content: flex-end;
		gap: 0.4rem;
	}
	.details p {
		font-size: 0.8rem;
	}
</style>
