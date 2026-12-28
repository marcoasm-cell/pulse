<script lang="ts">
	// Project, run, Pulse task and live app statuses.
	let { status }: { status: string } = $props();

	const live = $derived(status === 'running' || status === 'cloning' || status === 'starting');
</script>

<span class="badge {status.replaceAll(' ', '_')}">
	{#if live}<span class="pulse-dot"></span>{/if}
	{status.replaceAll('_', ' ')}
</span>

<style>
	.badge {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
		padding: 0.1rem 0.55rem;
		border-radius: 999px;
		font-size: 0.75rem;
		font-weight: 600;
		white-space: nowrap;
		background: var(--muted-bg);
		color: var(--muted);
	}
	.ready,
	.completed,
	.done {
		background: var(--ok-bg);
		color: var(--ok);
	}
	.running,
	.cloning,
	.starting,
	.in_progress {
		background: var(--info-bg);
		color: var(--info);
	}
	.failed,
	.rejected {
		background: var(--err-bg);
		color: var(--err);
	}
	.held,
	.not_prepared {
		background: var(--warn-bg);
		color: var(--warn);
	}
	.reviewed,
	.in_review {
		background: var(--accent-bg);
		color: var(--accent);
	}
	.pulse-dot {
		width: 0.4rem;
		height: 0.4rem;
	}
</style>
