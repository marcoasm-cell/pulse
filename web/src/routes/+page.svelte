<script lang="ts">
	import { api, type Project, type AgentRun, type User } from '#lib/api.ts';
	import ActivityChart from '#lib/ActivityChart.svelte';
	import { duration, firstLine, initials, message, timeAgo } from '#lib/format.ts';
	import { session } from '#lib/session.svelte.ts';
	import StatTile from '#lib/StatTile.svelte';
	import StatusBadge from '#lib/StatusBadge.svelte';

	let runs = $state<AgentRun[]>([]);
	let projects = $state<Project[]>([]);
	let users = $state<User[]>([]);
	let loaded = $state(false);
	let error = $state('');
	let now = $state(Date.now());

	const admin = $derived(session.user?.admin ?? false);

	async function load() {
		try {
			[runs, projects, users] = await Promise.all([
				api.runs({ limit: 500 }),
				api.projects(),
				admin ? api.users() : []
			]);
			loaded = true;
			error = '';
		} catch (err) {
			error = message(err);
		}
	}

	$effect(() => {
		load();
		const poll = setInterval(load, 5000);
		const tick = setInterval(() => (now = Date.now()), 1000);
		return () => {
			clearInterval(poll);
			clearInterval(tick);
		};
	});

	const projectName = $derived(new Map(projects.map((p) => [p.id, p.name])));
	const running = $derived(runs.filter((t) => t.status === 'running'));
	// Oldest first: that's the order the dispatcher picks them up.
	const queued = $derived(runs.filter((t) => t.status === 'queued').toReversed());
	const toReview = $derived(runs.filter((t) => t.status === 'completed' || t.status === 'held' || t.status === 'failed'));
	const recent = $derived(
		runs
			.filter((t) => t.finished_at)
			.toSorted((a, b) => b.finished_at!.localeCompare(a.finished_at!))
			.slice(0, 8)
	);
	const lastDay = $derived(
		runs.filter((t) => t.finished_at && now - new Date(t.finished_at).getTime() < 86400000)
	);
	const lastDayFailed = $derived(lastDay.filter((t) => t.status === 'failed' || t.status === 'rejected'));

	const projectStats = $derived(
		projects.map((p) => {
			const own = runs.filter((t) => t.project_id === p.id);
			return {
				project: p,
				running: own.some((t) => t.status === 'running'),
				open: own.filter((t) => t.status === 'queued' || t.status === 'running').length,
				review: own.filter((t) => t.status === 'completed' || t.status === 'held' || t.status === 'failed').length,
				last: own.map((t) => t.finished_at ?? t.started_at ?? t.created_at).sort().at(-1) ?? null
			};
		})
	);

	const greeting = $derived.by(() => {
		const h = new Date(now).getHours();
		return h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
	});
</script>

<div class="page-head">
	<div>
		<h1>{greeting}, {session.user?.name.split(' ')[0]}</h1>
		<p class="muted">Here's what's happening across your projects.</p>
	</div>
	<span class="live" class:off={!!error}>
		<span class="pulse-dot"></span>
		{error ? 'Offline' : 'Live'}
	</span>
</div>

{#if error}<p class="error">{error}</p>{/if}

<section class="tiles">
	<StatTile
		label="Running"
		value={running.length}
		tone="info"
		live={running.length > 0}
		hint={running.length ? `in ${new Set(running.map((t) => t.project_id)).size} project(s)` : 'Nothing running'}
		href="/runs"
	/>
	<StatTile
		label="Pending"
		value={queued.length}
		tone="muted"
		hint={queued.length ? `oldest ${timeAgo(queued[0].created_at, now)}` : 'Queue is empty'}
		href="/runs"
	/>
	<StatTile
		label="Awaiting review"
		value={toReview.length}
		tone="accent"
		hint="Completed, held or failed"
		href="/runs"
	/>
	<StatTile
		label="Finished · 24h"
		value={lastDay.length}
		tone={lastDayFailed.length ? 'err' : 'ok'}
		hint={lastDayFailed.length ? `${lastDayFailed.length} failed or rejected` : 'No failures'}
	/>
</section>

<div class="grid">
	<section class="card panel">
		<header>
			<h2>Now running & pending</h2>
			<a href="/runs">All runs →</a>
		</header>
		<ul class="list">
			{#each [...running, ...queued].slice(0, 8) as t (t.id)}
				<li class:running={t.status === 'running'}>
					<div class="main">
						<a href="/projects/{t.project_id}" class="title">{firstLine(t.prompt)}</a>
						<span class="muted small">
							{projectName.get(t.project_id) ?? `Project #${t.project_id}`} ·
							{t.status === 'running'
								? `running for ${duration(t.started_at, null, now)}`
								: `queued ${timeAgo(t.created_at, now)}`}
						</span>
					</div>
					<StatusBadge status={t.status} />
				</li>
			{:else}
				<li class="empty muted">{loaded ? 'All quiet. Nothing running or queued.' : 'Loading…'}</li>
			{/each}
		</ul>
	</section>

	<section class="card panel">
		<header>
			<h2>Recently finished</h2>
		</header>
		<ul class="list">
			{#each recent as t (t.id)}
				<li>
					<div class="main">
						<a href="/projects/{t.project_id}" class="title">{firstLine(t.prompt)}</a>
						<span class="muted small">
							{projectName.get(t.project_id) ?? `Project #${t.project_id}`} ·
							{timeAgo(t.finished_at, now)}
							{#if t.started_at}· took {duration(t.started_at, t.finished_at)}{/if}
						</span>
					</div>
					<StatusBadge status={t.status} />
				</li>
			{:else}
				<li class="empty muted">{loaded ? 'No finished runs yet.' : 'Loading…'}</li>
			{/each}
		</ul>
	</section>

	<section class="card panel wide chart">
		<header>
			<h2>Runs finished per day</h2>
			<span class="muted small">Last 14 days</span>
		</header>
		<ActivityChart {runs} />
	</section>

	<section class="card panel" class:wide={!admin}>
		<header>
			<h2>Projects</h2>
			<a href="/projects">Manage →</a>
		</header>
		<p class="summary muted small">
			{projects.length} total ·
			{projects.filter((p) => p.status === 'ready').length} ready
			{#if projects.some((p) => p.status === 'cloning')}
				· {projects.filter((p) => p.status === 'cloning').length} cloning
			{/if}
			{#if projects.some((p) => p.status === 'failed')}
				· <span class="error">{projects.filter((p) => p.status === 'failed').length} failed</span>
			{/if}
		</p>
		<ul class="list">
			{#each projectStats as s (s.project.id)}
				<li>
					<div class="main">
						<a href="/projects/{s.project.id}" class="title">
							{#if s.running}<span class="pulse-dot run"></span>{/if}
							{s.project.name}
						</a>
						<span class="muted small">
							{s.open} open · {s.review} to review
							{#if s.last}· active {timeAgo(s.last, now)}{/if}
						</span>
					</div>
					<StatusBadge status={s.project.status} />
				</li>
			{:else}
				<li class="empty muted">
					{#if loaded}No projects yet. <a href="/projects/new">Add one</a>{:else}Loading…{/if}
				</li>
			{/each}
		</ul>
	</section>

	{#if admin}
		<section class="card panel users">
			<header>
				<h2>Users</h2>
				<a href="/users">Manage →</a>
			</header>
			<p class="summary muted small">
				{users.length} total · {users.filter((u) => u.admin).length} admin(s)
			</p>
			<ul class="list">
				{#each users.slice(0, 6) as u (u.id)}
					<li>
						<span class="avatar">{initials(u.name)}</span>
						<div class="main">
							<span class="title">
								{u.name}
								{#if u.id === session.user?.id}<span class="tag">you</span>{/if}
								{#if u.admin}<span class="tag">admin</span>{/if}
							</span>
							<span class="muted small">{u.email} · joined {timeAgo(u.created_at, now)}</span>
						</div>
					</li>
				{/each}
			</ul>
			{#if users.length > 6}<a class="small" href="/users">and {users.length - 6} more…</a>{/if}
		</section>
	{/if}
</div>

<style>
	.live {
		display: inline-flex;
		align-items: center;
		gap: 0.5rem;
		padding: 0.3rem 0.75rem;
		border-radius: 999px;
		font-size: 0.8rem;
		font-weight: 600;
		background: var(--ok-bg);
		color: var(--ok);
	}
	.live.off {
		background: var(--err-bg);
		color: var(--err);
	}
	.tiles {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(12rem, 1fr));
		gap: 1rem;
		margin-bottom: 1rem;
	}
	.grid {
		display: grid;
		grid-template-columns: repeat(2, minmax(0, 1fr));
		gap: 1rem;
	}
	.wide {
		grid-column: 1 / -1;
	}
	.panel {
		padding: 1.25rem;
	}
	.panel header {
		display: flex;
		align-items: baseline;
		justify-content: space-between;
		gap: 1rem;
		margin-bottom: 0.75rem;
	}
	.panel header a {
		font-size: 0.85rem;
		text-decoration: none;
	}
	.summary {
		margin: -0.25rem 0 0.5rem;
	}
	.small {
		font-size: 0.8rem;
	}
	.list {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	.list li {
		display: flex;
		align-items: center;
		gap: 0.75rem;
		padding: 0.55rem 0.5rem;
		margin: 0 -0.5rem;
		border-radius: 8px;
		transition: background 0.15s;
	}
	.list li:not(.empty):hover {
		background: var(--muted-bg);
	}
	.list li.running {
		animation: glow 2s ease-in-out infinite;
	}
	@keyframes glow {
		50% {
			background: color-mix(in srgb, var(--info-bg) 50%, transparent);
		}
	}
	.list .empty {
		padding: 1rem 0.5rem;
	}
	.main {
		display: flex;
		flex-direction: column;
		flex: 1;
		min-width: 0;
	}
	.title {
		font-weight: 600;
		color: var(--text);
		text-decoration: none;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	a.title:hover {
		color: var(--accent);
	}
	.run {
		margin-right: 0.4rem;
		vertical-align: middle;
		color: var(--info);
	}
	.tag {
		padding: 0 0.4rem;
		border-radius: 4px;
		font-size: 0.7rem;
		font-weight: 600;
		background: var(--accent-bg);
		color: var(--accent);
	}

	/* Ultra-wide: three columns. Dense flow lets Projects fill the first row
	   next to the run lists, and the chart sit beside Users. */
	@media (min-width: 1800px) {
		.grid {
			grid-template-columns: repeat(3, minmax(0, 1fr));
			grid-auto-flow: dense;
		}
		.wide {
			grid-column: auto;
		}
		.chart {
			grid-column: span 2;
		}
		.grid:not(:has(.users)) .chart {
			grid-column: 1 / -1;
		}
	}

	@media (max-width: 760px) {
		.grid {
			grid-template-columns: minmax(0, 1fr);
		}
	}
</style>
