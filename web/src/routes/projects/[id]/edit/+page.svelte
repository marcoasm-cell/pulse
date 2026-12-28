<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type DatabaseEngine, type Project, type ProjectCommand, type TrackerSource } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import CommandsEditor from '#lib/CommandsEditor.svelte';
	import GitHostField from '#lib/GitHostField.svelte';
	import { session } from '#lib/session.svelte.ts';
	import StatusBadge from '#lib/StatusBadge.svelte';
	import TaskTrackerFields from '#lib/TaskTrackerFields.svelte';

	const id = $derived(Number(page.params.id));

	let project = $state<Project | null>(null);
	let name = $state('');
	// '' = not linked to a tracker project.
	let tracker = $state<TrackerSource | ''>('');
	let trackerId = $state('');
	let gitHostId = $state<number | null>(null);
	let commands = $state<ProjectCommand[]>([]);
	let databases = $state<DatabaseEngine[]>([]);
	let verifyCommand = $state('');
	let liveSetup = $state('');
	let liveStart = $state('');
	let livePublic = $state(false);
	const engines: { id: DatabaseEngine; name: string; vars: string }[] = [
		{ id: 'postgres', name: 'PostgreSQL', vars: 'POSTGRES_URL, PGHOST, PGPORT…' },
		{ id: 'mysql', name: 'MySQL', vars: 'MYSQL_URL, MYSQL_HOST, MYSQL_TCP_PORT…' }
	];

	function toggleDatabase(id: DatabaseEngine, on: boolean) {
		databases = on ? [...databases, id] : databases.filter((d) => d !== id);
	}
	// Only the owner's own connections can be picked, so only they see the field.
	const ownsProject = $derived(project?.user_id === session.user?.id);
	let busy = $state(false);
	let error = $state('');

	$effect(() => {
		api.project(id).then(
			(p) => {
				project = p;
				name = p.name;
				tracker = p.task_tracker ?? '';
				trackerId = p.task_tracker_id ?? '';
				gitHostId = p.git_host_id;
				commands = p.commands.map((c) => ({ ...c }));
				databases = [...p.databases];
				verifyCommand = p.verify_command ?? '';
				liveSetup = p.live_setup ?? '';
				liveStart = p.live_start ?? '';
				livePublic = p.live_public;
			},
			(err) => (error = message(err))
		);
	});

	async function save(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			await api.updateProject(id, {
				name,
				...(ownsProject && { git_host_id: gitHostId }),
				commands,
				databases,
				verify_command: verifyCommand,
				live_setup: liveSetup,
				live_start: liveStart,
				live_public: livePublic,
				task_tracker: tracker || null,
				task_tracker_id: tracker ? trackerId : null
			});
			goto('/projects');
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	async function remove() {
		if (!confirm(`Delete "${project?.name}"? This removes its clone and all its runs.`)) return;
		try {
			await api.deleteProject(id);
			goto('/projects');
		} catch (err) {
			error = message(err);
		}
	}
</script>

<div class="page-head">
	<div>
		<a href="/projects">← Projects</a>
		<h1>Edit project</h1>
	</div>
</div>

{#if project}
	<form class="card" onsubmit={save}>
		<label>Name <input bind:value={name} required /></label>
		{#if ownsProject}<GitHostField repoUrl={project.repo_url} bind:value={gitHostId} />{/if}
		<TaskTrackerFields bind:tracker bind:trackerId saved={project} />
		<CommandsEditor bind:commands />
		<fieldset>
			<legend>Check before pushing</legend>
			<p class="muted hint">
				Pulse runs this on an agent's changes, in the sandbox. If it fails, the changes are held for you to
				approve instead of going to dev. Leave it empty for no check.
			</p>
			<label
				>Command <input class="mono" bind:value={verifyCommand} maxlength="2000" placeholder="npm ci && npm test" /></label
			>
		</fieldset>
		<fieldset>
			<legend>Temporary databases</legend>
			<p class="muted hint">
				Started empty for every run, command, terminal and the live app, in its sandbox, and thrown away
				when it ends. The first one checked is also <code>DATABASE_URL</code>; their user can create more
				databases (e.g. for tests).
			</p>
			{#each engines as e (e.id)}
				<label class="check">
					<input
						type="checkbox"
						checked={databases.includes(e.id)}
						onchange={(ev) => toggleDatabase(e.id, ev.currentTarget.checked)}
					/>
					{e.name} <span class="muted">({e.vars})</span>
				</label>
			{/each}
		</fieldset>
		<fieldset>
			<legend>Live app</legend>
			<p class="muted hint">
				How dev runs on the server, at its own address. Setup runs first (dependencies, migrations, seeds), then
				the start command, which must listen on <code>$PORT</code> (127.0.0.1) and keep running. The app's host is
				in <code>$PULSE_LIVE_HOST</code>, for frameworks that check it.
			</p>
			<label
				>Setup <input class="mono" bind:value={liveSetup} maxlength="2000" placeholder="npm ci && npx prisma migrate deploy" /></label
			>
			<label
				>Start <input class="mono" bind:value={liveStart} maxlength="2000" placeholder="npm run dev -- --port $PORT" /></label
			>
			<label class="check">
				<input type="checkbox" bind:checked={livePublic} />
				Public: anyone with the address can use it
			</label>
			{#if livePublic}
				<p class="muted hint">
					No Pulse account needed, and it keeps running until someone stops it. It's your dev code on the internet:
					don't use real data, and change any default passwords in the seeds.
				</p>
			{/if}
		</fieldset>
		<dl>
			<dt>Repository</dt>
			<dd>{project.repo_url}</dd>
			<dt>Folder</dt>
			<dd>{project.repo_name}</dd>
			<dt>Branch</dt>
			<dd>{project.branch ?? '—'}</dd>
			<dt>Status</dt>
			<dd><StatusBadge status={project.status} /></dd>
		</dl>
		{#if error}<p class="error">{error}</p>{/if}
		<div class="buttons">
			<button type="button" class="danger" onclick={remove}>Delete project</button>
			<a class="button" href="/projects">Cancel</a>
			<button class="primary" disabled={busy}>Save changes</button>
		</div>
	</form>
{:else if error}
	<p class="error">{error}</p>
{/if}

<style>
	form {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		max-width: 32rem;
		padding: 1.5rem;
	}
	dl {
		display: grid;
		grid-template-columns: auto 1fr;
		gap: 0.4rem 1rem;
		margin: 0;
		font-size: 0.85rem;
	}
	dt {
		color: var(--muted);
	}
	dd {
		margin: 0;
		word-break: break-all;
	}
	fieldset {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin: 0;
		padding: 0;
		border: 0;
		min-width: 0;
	}
	legend {
		margin-bottom: 0.25rem;
		padding: 0;
		font-weight: 600;
	}
	.hint {
		font-size: 0.75rem;
	}
	.check {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		font-size: 0.9rem;
	}
	.check input {
		width: auto;
	}
	.mono {
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
	}
	.buttons {
		display: flex;
		gap: 0.5rem;
	}
	.buttons .danger {
		margin-right: auto;
	}
	p {
		margin: 0;
	}
</style>
