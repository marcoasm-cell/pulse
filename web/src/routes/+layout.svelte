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

	// On phones the sidebar collapses into a full-screen menu behind a hamburger.
	let menuOpen = $state(false);
	let burger = $state<HTMLButtonElement>();

	// Close the menu when navigating (also covers links inside the user menu).
	$effect(() => {
		void page.url.pathname;
		menuOpen = false;
	});

	// While open, keep the page behind it from scrolling, and close it if the
	// screen grows past the phone layout (e.g. rotating a tablet).
	$effect(() => {
		if (!menuOpen) return;
		const root = document.documentElement;
		const overflow = root.style.overflow;
		root.style.overflow = 'hidden';
		const wide = matchMedia('(min-width: 761px)');
		const close = () => wide.matches && (menuOpen = false);
		wide.addEventListener('change', close);
		return () => {
			root.style.overflow = overflow;
			wide.removeEventListener('change', close);
		};
	});

	function onkeydown(e: KeyboardEvent) {
		if (e.key !== 'Escape' || !menuOpen) return;
		menuOpen = false;
		burger?.focus();
	}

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
<svelte:window {onkeydown} />

<svelte:head>
	<link rel="icon" href={favicon} />
	<title>Pulse</title>
</svelte:head>

{#if session.user}
	<div class="shell">
		<aside class:open={menuOpen}>
			<div class="top">
				<a href="/" class="brand"><Logo live={running > 0} /> Pulse</a>
				<button
					class="burger"
					aria-label={menuOpen ? 'Close menu' : 'Open menu'}
					aria-expanded={menuOpen}
					aria-controls="sidebar-menu"
					bind:this={burger}
					onclick={() => (menuOpen = !menuOpen)}
				>
					<Icon name={menuOpen ? 'x' : 'menu'} size={22} />
					{#if !menuOpen && running + queued > 0}
						<span class="badge" class:live={running > 0}></span>
					{/if}
				</button>
			</div>
			<div class="drawer" id="sidebar-menu">
				<nav>
					{#each visibleNav as item (item.href)}
						<a href={item.href} class:active={active(item.href)} onclick={() => (menuOpen = false)}>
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
			</div>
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
	.top {
		display: flex;
		align-items: center;
		justify-content: space-between;
	}
	.burger {
		display: none;
	}
	.drawer {
		display: flex;
		flex-direction: column;
		gap: 1.5rem;
		flex: 1;
		min-height: 0;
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
		/* Phones: a slim top bar with the brand and a hamburger that opens
		   the navigation as a full-screen menu. */
		aside {
			position: sticky;
			z-index: 30;
			height: auto;
			gap: 0;
			padding: 0;
			border-right: none;
			border-bottom: 1px solid var(--border);
		}
		.top {
			min-height: 3.5rem;
			padding: 0.4rem 0.5rem 0.4rem 1rem;
		}
		.burger {
			position: relative;
			display: inline-flex;
			align-items: center;
			justify-content: center;
			width: 2.75rem;
			height: 2.75rem;
			padding: 0;
			border: none;
			border-radius: 10px;
			background: none;
			color: var(--text);
		}
		.burger:hover,
		.burger:focus-visible {
			background: var(--muted-bg);
		}
		/* Hint at queued/running work while the menu is closed. */
		.badge {
			position: absolute;
			top: 0.55rem;
			right: 0.55rem;
			width: 0.5rem;
			height: 0.5rem;
			border-radius: 50%;
			background: var(--muted);
			box-shadow: 0 0 0 2px var(--surface);
		}
		.badge.live {
			background: var(--info);
		}
		.drawer {
			display: none;
		}
		aside.open {
			position: fixed;
			inset: 0;
			height: 100vh;
			height: 100dvh;
			border-bottom: none;
		}
		aside.open .top {
			border-bottom: 1px solid var(--border);
		}
		aside.open .drawer {
			display: flex;
			overflow-y: auto;
			overscroll-behavior: contain;
			padding: 1rem 1rem calc(1rem + env(safe-area-inset-bottom));
			animation: drawer-in 0.18s ease-out;
		}
		@keyframes drawer-in {
			from {
				opacity: 0;
				transform: translateY(-6px);
			}
		}
		nav a {
			gap: 0.9rem;
			padding: 0.8rem 0.9rem;
			font-size: 1.05rem;
		}
		nav a.active::before {
			left: -1rem;
		}
		main {
			padding: 1.5rem 1rem 2rem;
		}
	}
</style>
