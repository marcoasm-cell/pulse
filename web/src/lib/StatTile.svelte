<script lang="ts">
	import { Tween } from 'svelte/motion';
	import { cubicOut } from 'svelte/easing';

	let {
		label,
		value,
		hint = '',
		tone = 'muted',
		live = false,
		href
	}: {
		label: string;
		value: number;
		hint?: string;
		tone?: 'muted' | 'info' | 'ok' | 'err' | 'accent';
		live?: boolean;
		href?: string;
	} = $props();

	// Counts up to the value on load and eases between updates.
	const shown = new Tween(0, { duration: 700, easing: cubicOut });
	$effect(() => {
		shown.target = value;
	});
</script>

<a class="tile card {tone}" class:live {href}>
	<span class="label">
		{#if live}<span class="pulse-dot"></span>{/if}
		{label}
	</span>
	<span class="value">{Math.round(shown.current)}</span>
	{#if hint}<span class="hint muted">{hint}</span>{/if}
</a>

<style>
	.tile {
		position: relative;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		overflow: hidden;
		color: var(--text);
		text-decoration: none;
		transition:
			transform 0.2s,
			box-shadow 0.2s,
			border-color 0.2s;
	}
	.tile:hover {
		transform: translateY(-2px);
		border-color: var(--tone);
		box-shadow: 0 6px 18px -8px color-mix(in srgb, var(--tone) 45%, transparent);
	}
	.tile::before {
		content: '';
		position: absolute;
		inset: 0 0 auto;
		height: 3px;
		background: var(--tone);
	}
	.muted {
		--tone: var(--muted);
	}
	.info {
		--tone: var(--info);
	}
	.ok {
		--tone: var(--ok);
	}
	.err {
		--tone: var(--err);
	}
	.accent {
		--tone: var(--accent);
	}
	.live {
		animation: breathe 2.4s ease-in-out infinite;
	}
	@keyframes breathe {
		50% {
			box-shadow: 0 0 0 4px color-mix(in srgb, var(--tone) 18%, transparent);
		}
	}
	.label {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--muted);
	}
	.pulse-dot {
		color: var(--tone);
	}
	.value {
		font-size: 2.2rem;
		font-weight: 700;
		letter-spacing: -0.03em;
		font-variant-numeric: tabular-nums;
		line-height: 1.2;
	}
	.hint {
		font-size: 0.8rem;
	}
</style>
