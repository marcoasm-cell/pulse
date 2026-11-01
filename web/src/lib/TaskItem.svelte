<script lang="ts">
	import { api, type Task } from './api';
	import { duration, firstLine, message, timeAgo } from './format';
	import Icon from './Icon.svelte';
	import StatusBadge from './StatusBadge.svelte';

	let {
		task,
		onchange,
		onfollowup
	}: { task: Task; onchange: () => void; onfollowup?: (t: Task) => void } = $props();

	let open = $state(false);
	let busy = $state(false);
	let error = $state('');

	const pending = $derived(task.status === 'queued' || task.status === 'running');
	const reviewable = $derived(task.status === 'completed' || task.status === 'failed');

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
</script>

<li class="task {task.status}">
	<div class="row">
		<button class="title" onclick={() => (open = !open)} aria-expanded={open}>
			<span class="chevron" class:open><Icon name="chevron" size={14} /></span>
			<span class="id">#{task.id}</span>
			<span class="text">{firstLine(task.prompt)}</span>
		</button>
		<span class="meta muted">
			{#if task.status === 'running'}
				running {duration(task.started_at, null)}
			{:else if task.finished_at}
				{timeAgo(task.finished_at)}
			{:else}
				{timeAgo(task.created_at)}
			{/if}
		</span>
		{#if task.commit_sha}<code>{task.commit_sha.slice(0, 7)}</code>{/if}
		<StatusBadge status={task.status} />
		<div class="actions">
			{#if pending}
				<button disabled={busy} onclick={() => act(() => api.cancelTask(task.id))}>
					<Icon name="stop" size={14} /> Cancel
				</button>
			{/if}
			{#if reviewable}
				<button
					class="ok"
					disabled={busy}
					title="Mark as reviewed"
					onclick={() => act(() => api.reviewTask(task.id, 'reviewed'))}
				>
					<Icon name="check" size={14} /> Review
				</button>
				<button
					class="danger"
					disabled={busy}
					title="Reject"
					onclick={() => act(() => api.reviewTask(task.id, 'rejected'))}
				>
					<Icon name="x" size={14} /> Reject
				</button>
			{/if}
			{#if onfollowup && !pending}
				<button onclick={() => onfollowup(task)}><Icon name="reply" size={14} /> Follow up</button>
			{/if}
		</div>
	</div>
	{#if error}<p class="error">{error}</p>{/if}
	{#if open}
		<div class="details fade-up">
			<pre>{task.prompt}</pre>
			{#if task.result}<pre>{task.result}</pre>{/if}
			{#if task.error}<pre class="error">{task.error}</pre>{/if}
			<p class="muted">
				{task.provider}{task.model ? ` · ${task.model}` : ''} · created {new Date(
					task.created_at
				).toLocaleString()}
				{#if task.started_at}· took {duration(task.started_at, task.finished_at)}{/if}
				{#if task.parent_task_id}· follow-up to #{task.parent_task_id}{/if}
			</p>
		</div>
	{/if}
</li>

<style>
	.task {
		list-style: none;
		padding: 0.6rem 0.9rem;
		border-left: 3px solid transparent;
		transition: background 0.15s;
	}
	.task:not(:first-child) {
		border-top: 1px solid var(--border);
	}
	.task:hover {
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
	.details {
		margin: 0.5rem 0 0 1.4rem;
	}
	.details p {
		font-size: 0.8rem;
	}
</style>
