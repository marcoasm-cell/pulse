<script lang="ts">
	import '../app.css';
	import favicon from '#lib/assets/favicon.svg';
	import { dev } from '$app/env';
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api } from '#lib/api.ts';
	import Icon from '#lib/Icon.svelte';
	import Logo from '#lib/Logo.svelte';
	import { isApp, openExternal } from '#lib/backend.ts';
	import { session } from '#lib/session.svelte.ts';
	import UpdateNotice from '#lib/UpdateNotice.svelte';
	import UserMenu from '#lib/UserMenu.svelte';
	import type { LayoutProps } from './$types';

	let { children }: LayoutProps = $props();

	const nav = [
		{ href: '/', label: 'Dashboard', icon: 'dashboard' },
		{ href: '/tasks', label: 'Tasks', icon: 'tasks' },
		{ href: '/runs', label: 'Runs', icon: 'runs' },
		{ href: '/chats', label: 'Chat', icon: 'chat' },
		{ href: '/projects', label: 'Projects', icon: 'projects' },
		{ href: '/users', label: 'Users', icon: 'users', admin: true },
		{ href: '/organizations', label: 'Organizations', icon: 'organization', admin: true }
	] as const;
	// Only admins see the users and organizations.
	const visibleNav = $derived(nav.filter((item) => !('admin' in item) || session.user?.admin));

	// Queued/running counts for the sidebar, refreshed in the background.
	let running = $state(0);
	let queued = $state(0);

	function active(href: string) {
		const path = page.url.pathname;
		return href === '/' ? path === '/' : path === href || path.startsWith(`${href}/`);
	}

	$effect(() => {
		if (!session.token && page.url.pathname !== '/login') goto('/login');
		else if (session.user && !session.user.admin && (active('/users') || active('/organizations'))) goto('/');
	});

	$effect(() => {
		if (isApp || !('serviceWorker' in navigator)) return;
		navigator.serviceWorker.register('/service-worker.js', { type: dev ? 'module' : 'classic' });
	});

	// In the desktop app, links to other sites open in the system browser.
	function onclick(e: MouseEvent) {
		const a = (e.target as Element | null)?.closest?.('a[href]') as HTMLAnchorElement | null;
		if (!a || e.defaultPrevented || a.origin === location.origin) return;
		if (a.protocol !== 'http:' && a.protocol !== 'https:') return;
		if (openExternal(a.href)) e.preventDefault();
	}

	// Only re-run when the token itself changes: refreshing the profile below
	// replaces the session object but keeps the token.
	const token = $derived(session.token);

	$effect(() => {
		if (!token) return;
		api.me().then((u) => session.setUser(u), () => {});
		const refresh = () =>
			api.runs({ status: 'queued,running', limit: 500 }).then((runs) => {
				running = runs.filter((t) => t.status === 'running').length;
				queued = runs.length - running;
			}, () => {});
		refresh();
		const timer = setInterval(refresh, 5000);
		return () => clearInterval(timer);
	});
</script>

<svelte:document {onclick} />

<svelte:head>
	<link rel="icon" href={favicon} />
	<title>Pulse</title>
</svelte:head>

{#if session.user}
	<div class="shell">
		<aside>
			<a href="/" class="brand"><Logo live={running > 0} /> Pulse</a>
			<nav>
				{#each visibleNav as item (item.href)}
					<a href={item.href} class:active={active(item.href)}>
						<Icon name={item.icon} />
						<span class="label">{item.label}</span>
						{#if item.href === '/runs' && running + queued > 0}
							<span class="count" class:live={running > 0} title="{running} running, {queued} queued">
								{#if running > 0}<span class="pulse-dot"></span>{/if}
								{running + queued}
							</span>
						{/if}
					</a>
				{/each}
			</nav>
			<div class="me"><UserMenu /></div>
		</aside>
		<main>
			{#key page.url.pathname}
				<div class="fade-up">{@render children()}</div>
			{/key}
		</main>
	</div>
{:else}
	<main>{@render children()}</main>
{/if}

<UpdateNotice />

<style>
	.shell {
		display: grid;
		grid-template-columns: 15rem minmax(0, 1fr);
		min-height: 100vh;
	}
	aside {
		position: sticky;
		top: 0;
		height: 100vh;
		display: flex;
		flex-direction: column;
		gap: 1.5rem;
		padding: 1.25rem 0.75rem;
		background: var(--surface);
		border-right: 1px solid var(--border);
	}
	.brand {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		padding: 0 0.5rem;
		font-size: 1.2rem;
		font-weight: 800;
		letter-spacing: -0.03em;
		color: var(--text);
		text-decoration: none;
	}
	nav {
		display: flex;
		flex-direction: column;
		gap: 0.2rem;
		flex: 1;
	}
	nav a {
		position: relative;
		display: flex;
		align-items: center;
		gap: 0.7rem;
		padding: 0.55rem 0.75rem;
		border-radius: 8px;
		color: var(--muted);
		font-weight: 500;
		text-decoration: none;
		transition:
			background 0.15s,
			color 0.15s;
	}
	nav a:hover {
		background: var(--muted-bg);
		color: var(--text);
	}
	nav a.active {
		background: var(--accent-bg);
		color: var(--accent);
		font-weight: 600;
	}
	nav a.active::before {
		content: '';
		position: absolute;
		left: -0.75rem;
		top: 0.4rem;
		bottom: 0.4rem;
		width: 3px;
		border-radius: 0 3px 3px 0;
		background: var(--accent);
	}
	.count {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
		margin-left: auto;
		padding: 0 0.5rem;
		border-radius: 999px;
		font-size: 0.75rem;
		font-weight: 700;
		background: var(--muted-bg);
		color: var(--muted);
	}
	.count.live {
		background: var(--info-bg);
		color: var(--info);
	}
	.count .pulse-dot {
		width: 0.35rem;
		height: 0.35rem;
	}
	.me {
		padding-top: 0.75rem;
		border-top: 1px solid var(--border);
	}
	main {
		width: 100%;
		max-width: 1120px;
		margin: 0 auto;
		padding: 2rem 1.5rem 3rem;
		min-width: 0;
	}

	/* Wide and ultra-wide screens: let the content use the extra width
	   instead of leaving a narrow column in the middle. */
	@media (min-width: 1600px) {
		.shell {
			grid-template-columns: 16rem minmax(0, 1fr);
		}
		main {
			max-width: 1520px;
			padding: 2.5rem 2.5rem 3rem;
		}
	}
	@media (min-width: 2200px) {
		main {
			max-width: 2200px;
			padding-inline: 3rem;
		}
	}

	@media (max-width: 760px) {
		.shell {
			grid-template-columns: minmax(0, 1fr);
		}
		aside {
			position: sticky;
			z-index: 10;
			height: auto;
			flex-direction: row;
			align-items: center;
			gap: 0.5rem;
			padding: 0.5rem 1rem;
			border-right: none;
			border-bottom: 1px solid var(--border);
		}
		nav {
			flex-direction: row;
			flex: 1;
		}
		nav a {
			padding: 0.45rem 0.6rem;
		}
		nav a .label {
			display: none;
		}
		nav a.active::before {
			display: none;
		}
		.me {
			padding: 0;
			border: none;
		}
		main {
			padding: 1.5rem 1rem 2rem;
		}
	}
</style>
