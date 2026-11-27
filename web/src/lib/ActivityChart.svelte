<script lang="ts">
	import type { AgentRun } from './api';

	// Runs finished per day over the last `days` days, one column per day.
	let { runs, days = 14 }: { runs: AgentRun[]; days?: number } = $props();

	let hovered = $state<number | null>(null);

	const columns = $derived.by(() => {
		const today = new Date();
		today.setHours(0, 0, 0, 0);
		const cols = Array.from({ length: days }, (_, i) => {
			const day = new Date(today);
			day.setDate(today.getDate() - (days - 1 - i));
			return { day, count: 0 };
		});
		for (const t of runs) {
			if (!t.finished_at) continue;
			const d = new Date(t.finished_at);
			d.setHours(0, 0, 0, 0);
			const i = Math.round((d.getTime() - cols[0].day.getTime()) / 86400000);
			if (i >= 0 && i < days) cols[i].count++;
		}
		return cols;
	});
	const max = $derived(Math.max(1, ...columns.map((c) => c.count)));
	const total = $derived(columns.reduce((n, c) => n + c.count, 0));

	const label = (d: Date) => d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
</script>

<figure>
	<div class="plot" role="img" aria-label="{total} runs finished in the last {days} days">
		<span class="max muted">{max}</span>
		{#each columns as c, i (c.day.getTime())}
			<button
				class="col"
				onmouseenter={() => (hovered = i)}
				onmouseleave={() => (hovered = null)}
				onfocus={() => (hovered = i)}
				onblur={() => (hovered = null)}
				aria-label="{label(c.day)}: {c.count} finished"
			>
				<span
					class="bar"
					class:empty={c.count === 0}
					style:height="{(c.count / max) * 100}%"
					style:animation-delay="{i * 30}ms"
				></span>
				{#if hovered === i}
					<span class="tip" class:right={i > days / 2}>
						<strong>{c.count}</strong> finished<br /><span class="muted">{label(c.day)}</span>
					</span>
				{/if}
			</button>
		{/each}
	</div>
	<figcaption class="muted">
		<span>{label(columns[0].day)}</span>
		<span>Today</span>
	</figcaption>
</figure>

<style>
	figure {
		margin: 0;
	}
	.plot {
		position: relative;
		display: flex;
		align-items: flex-end;
		gap: 2px;
		height: 8rem;
		border-bottom: 1px solid var(--border);
	}
	.max {
		position: absolute;
		top: -0.2rem;
		left: 0;
		font-size: 0.7rem;
	}
	.col {
		position: relative;
		flex: 1;
		height: 100%;
		display: flex;
		align-items: flex-end;
		justify-content: center;
		padding: 0;
		border: none;
		border-radius: 0;
		background: none;
	}
	.bar {
		width: min(100%, 1.25rem);
		min-height: 2px;
		border-radius: 4px 4px 0 0;
		background: var(--accent);
		opacity: 0.85;
		transform-origin: bottom;
		animation: grow 0.6s cubic-bezier(0.2, 0.8, 0.2, 1) both;
		transition: opacity 0.15s;
	}
	.bar.empty {
		background: var(--border);
	}
	.col:hover .bar,
	.col:focus-visible .bar {
		opacity: 1;
		filter: brightness(1.15);
	}
	@keyframes grow {
		from {
			transform: scaleY(0);
		}
	}
	.tip {
		position: absolute;
		bottom: calc(100% + 0.25rem);
		left: 0;
		z-index: 2;
		padding: 0.35rem 0.6rem;
		border: 1px solid var(--border);
		border-radius: 6px;
		background: var(--surface);
		color: var(--text);
		font-size: 0.75rem;
		text-align: left;
		white-space: nowrap;
		box-shadow: 0 4px 12px rgb(0 0 0 / 0.12);
		pointer-events: none;
	}
	.tip.right {
		left: auto;
		right: 0;
	}
	figcaption {
		display: flex;
		justify-content: space-between;
		margin-top: 0.35rem;
		font-size: 0.7rem;
	}
</style>
