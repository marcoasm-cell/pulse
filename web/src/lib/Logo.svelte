<script lang="ts">
	// Heartbeat line; `live` makes it trace continuously.
	let { live = false }: { live?: boolean } = $props();
</script>

<svg class:live viewBox="0 0 48 24" width="36" height="18" aria-hidden="true">
	<path d="M1 12h10l4-9 6 18 5-14 3 5h18" pathLength="100" />
</svg>

<style>
	path {
		fill: none;
		stroke: var(--accent);
		stroke-width: 2.5;
		stroke-linecap: round;
		stroke-linejoin: round;
		stroke-dasharray: 100;
	}
	.live path {
		stroke-dasharray: 60 40;
		animation: trace 1.8s linear infinite;
	}
	@keyframes trace {
		from {
			stroke-dashoffset: 100;
		}
		to {
			stroke-dashoffset: 0;
		}
	}
</style>
