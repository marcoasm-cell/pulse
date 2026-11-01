<script lang="ts">
	let { status }: { status: string } = $props();

	const live = $derived(status === 'running' || status === 'cloning');
</script>

<span class="badge {status}">
	{#if live}<span class="pulse-dot"></span>{/if}
	{status}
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
	.completed {
		background: var(--ok-bg);
		color: var(--ok);
	}
	.running,
	.cloning {
		background: var(--info-bg);
		color: var(--info);
	}
	.failed,
	.rejected {
		background: var(--err-bg);
		color: var(--err);
	}
	.reviewed {
		background: var(--accent-bg);
		color: var(--accent);
	}
	.pulse-dot {
		width: 0.4rem;
		height: 0.4rem;
	}
</style>
