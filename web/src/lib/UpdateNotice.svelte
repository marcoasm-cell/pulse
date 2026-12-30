<script lang="ts">
	import { checkForUpdate, installUpdate, isTauri } from './backend';
	import { message } from './format';

	const INTERVAL = 6 * 60 * 60 * 1000;

	let version = $state<string | null>(null);
	let dismissed = $state<string | null>(null);
	let installing = $state(false);
	let error = $state('');

	$effect(() => {
		if (!isTauri) return;
		// Offline or GitHub unreachable: try again next time.
		const check = () =>
			checkForUpdate().then(
				(v) => (version = v),
				(err) => console.warn('Update check failed:', err)
			);
		check();
		const timer = setInterval(check, INTERVAL);
		return () => clearInterval(timer);
	});

	async function install() {
		installing = true;
		error = '';
		try {
			await installUpdate();
		} catch (err) {
			// Tauri commands reject with a plain string.
			error = typeof err === 'string' ? err : message(err);
			installing = false;
		}
	}
</script>

{#if version && version !== dismissed}
	<div class="notice" role="status">
		<strong>Pulse {version} is available</strong>
		{#if error}<span class="error">Update failed: {error}</span>{/if}
		<div class="actions">
			<button class="primary" disabled={installing} onclick={install}>
				{installing ? 'Updating…' : 'Update and restart'}
			</button>
			<button disabled={installing} onclick={() => (dismissed = version)}>Later</button>
		</div>
	</div>
{/if}

<style>
	.notice {
		position: fixed;
		right: 1rem;
		bottom: 1rem;
		z-index: 50;
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		max-width: min(22rem, calc(100vw - 2rem));
		padding: 0.9rem 1rem;
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 10px;
		box-shadow: 0 8px 24px rgb(0 0 0 / 0.15);
	}
	.error {
		color: var(--err);
		font-size: 0.85rem;
		overflow-wrap: anywhere;
	}
	.actions {
		display: flex;
		gap: 0.5rem;
	}
</style>
