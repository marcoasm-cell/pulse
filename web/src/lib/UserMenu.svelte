<script lang="ts">
	import { page } from '$app/state';
	import { api } from './api';
	import { initials, message } from './format';
	import Icon from './Icon.svelte';
	import { session } from './session.svelte';

	let open = $state(false);
	let root = $state<HTMLElement>();
	let switching = $state(false);
	let error = $state('');

	const organization = $derived(session.user?.organization ?? null);
	const organizations = $derived(session.user?.organizations ?? []);

	// Switching reloads the app in the other organization.
	async function switchTo(id: number) {
		if (switching || id === organization?.id) return;
		switching = true;
		error = '';
		try {
			await session.switchOrganization(id);
		} catch (err) {
			error = message(err);
			switching = false;
		}
	}

	async function createOrganization() {
		const name = prompt('Name of the new organization')?.trim();
		if (!name) return;
		switching = true;
		error = '';
		try {
			const created = await api.createOrganization(name);
			await session.switchOrganization(created.id);
		} catch (err) {
			error = message(err);
			switching = false;
		}
	}

	// Close when navigating, clicking elsewhere or pressing Escape.
	$effect(() => {
		void page.url.pathname;
		open = false;
	});

	function outside(e: MouseEvent) {
		if (open && !root?.contains(e.target as Node)) open = false;
	}
</script>

<svelte:window onclick={outside} onkeydown={(e) => e.key === 'Escape' && (open = false)} />

{#if session.user}
	<div class="menu-root" bind:this={root}>
		<button
			class="trigger"
			class:open
			aria-haspopup="menu"
			aria-expanded={open}
			onclick={() => (open = !open)}
		>
			<span class="avatar">{initials(session.user.name)}</span>
			<span class="who">
				<strong>{session.user.name}</strong>
				<span class="muted">{organization?.name ?? session.user.email}</span>
			</span>
			<span class="chevron"><Icon name="chevron" size={14} /></span>
		</button>

		{#if open}
			<div class="menu" role="menu">
				<div class="head">
					<strong>{session.user.name}</strong>
					<span class="muted">{session.user.email}</span>
				</div>
				<span class="label">Organizations</span>
				{#each organizations as org (org.id)}
					<button
						role="menuitemradio"
						aria-checked={org.id === organization?.id}
						class="org"
						class:current={org.id === organization?.id}
						disabled={switching}
						onclick={() => switchTo(org.id)}
					>
						<Icon name="organization" size={16} />
						<span class="org-name">{org.name}</span>
						{#if org.role === 'admin'}<span class="tag">admin</span>{/if}
						{#if org.id === organization?.id}<span class="tick"><Icon name="check" size={14} /></span>{/if}
					</button>
				{/each}
				<button role="menuitem" disabled={switching} onclick={createOrganization}>
					<Icon name="plus" size={16} /> New organization
				</button>
				{#if error}<span class="err">{error}</span>{/if}
				<hr />
				<a role="menuitem" href="/profile"><Icon name="user" size={16} /> Profile</a>
				<a role="menuitem" href="/settings"><Icon name="settings" size={16} /> Settings</a>
				<hr />
				<button role="menuitem" class="out" onclick={() => session.clear()}>
					<Icon name="logout" size={16} /> Sign out
				</button>
			</div>
		{/if}
	</div>
{/if}

<style>
	.menu-root {
		position: relative;
	}
	.trigger {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		width: 100%;
		padding: 0.5rem;
		border: 1px solid transparent;
		border-radius: 8px;
		background: none;
		text-align: left;
	}
	.trigger:hover,
	.trigger.open {
		background: var(--muted-bg);
		border-color: transparent;
	}
	.who {
		display: flex;
		flex-direction: column;
		flex: 1;
		min-width: 0;
		line-height: 1.3;
	}
	.who strong,
	.who span,
	.head span {
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
		font-size: 0.85rem;
	}
	.who span {
		font-size: 0.75rem;
	}
	.chevron {
		display: inline-flex;
		color: var(--muted);
		transform: rotate(-90deg);
		transition: transform 0.2s;
	}
	.open .chevron {
		transform: rotate(90deg);
	}
	.menu {
		position: absolute;
		left: 0;
		right: 0;
		bottom: calc(100% + 0.4rem);
		z-index: 20;
		display: flex;
		flex-direction: column;
		padding: 0.35rem;
		border: 1px solid var(--border);
		border-radius: 10px;
		background: var(--surface);
		box-shadow: 0 10px 30px -10px rgb(0 0 0 / 0.3);
		animation: pop 0.15s ease-out;
		transform-origin: bottom;
	}
	@keyframes pop {
		from {
			opacity: 0;
			transform: translateY(4px) scale(0.98);
		}
	}
	.head {
		display: flex;
		flex-direction: column;
		padding: 0.4rem 0.6rem 0.5rem;
		line-height: 1.3;
		border-bottom: 1px solid var(--border);
		margin-bottom: 0.3rem;
	}
	.head strong {
		font-size: 0.85rem;
	}
	.menu a,
	.menu button {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		padding: 0.45rem 0.6rem;
		border: none;
		border-radius: 6px;
		background: none;
		color: var(--text);
		font-size: 0.9rem;
		text-decoration: none;
		text-align: left;
	}
	.menu a:hover,
	.menu button:hover {
		background: var(--muted-bg);
	}
	.menu button:disabled {
		opacity: 0.6;
		cursor: default;
	}
	.label {
		padding: 0.3rem 0.6rem 0.2rem;
		color: var(--muted);
		font-size: 0.7rem;
		font-weight: 600;
		text-transform: uppercase;
		letter-spacing: 0.04em;
	}
	.org-name {
		flex: 1;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.menu .org.current {
		font-weight: 600;
	}
	.tag {
		font-size: 0.7rem;
		padding: 0 0.4rem;
		border-radius: 999px;
		background: var(--muted-bg);
		color: var(--muted);
	}
	.tick {
		display: inline-flex;
		color: var(--accent);
	}
	.err {
		padding: 0.3rem 0.6rem;
		color: var(--err);
		font-size: 0.8rem;
	}
	.menu .out {
		color: var(--err);
	}
	.menu .out:hover {
		background: var(--err-bg);
	}
	hr {
		width: 100%;
		margin: 0.3rem 0;
		border: none;
		border-top: 1px solid var(--border);
	}

	/* Phones: the sidebar is a top bar, so show just the avatar and open downwards. */
	@media (max-width: 760px) {
		.trigger {
			padding: 0.2rem;
		}
		.who,
		.chevron {
			display: none;
		}
		.menu {
			left: auto;
			right: 0;
			bottom: auto;
			top: calc(100% + 0.4rem);
			width: 15rem;
			transform-origin: top;
		}
	}
</style>
