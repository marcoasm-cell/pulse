<!-- Getting a project ready for agents: installs its languages and dependencies and tries its tests. -->
<script lang="ts">
	import { api, type DatabaseEngine, type Preparation, type PreparationStep, type Project } from './api';
	import { duration, message } from './format';
	import Icon from './Icon.svelte';
	import StatusBadge from './StatusBadge.svelte';

	let { project, manages, onchange }: { project: Project; manages: boolean; onchange: () => void } = $props();

	let prep = $state<Preparation | null>(null);
	let editing = $state(false);
	let busy = $state(false);
	let error = $state('');
	// The step whose output is shown.
	let shown = $state('');

	let languages = $state('');
	let dependencies = $state('');
	let tests = $state('');
	let databases = $state<DatabaseEngine[]>([]);

	const run = $derived(prep?.run ?? null);
	const active = $derived(run?.status === 'queued' || run?.status === 'running');
	const status = $derived(
		!run ? 'not prepared' : active ? run.status : run.status === 'completed' ? 'ready' : run.status
	);
	const tested = $derived(run?.steps.some((s) => s.name === 'tests') ?? false);
	const titles = { languages: 'Languages', dependencies: 'Dependencies', tests: 'Tests' };
	const engines: { id: DatabaseEngine; name: string }[] = [
		{ id: 'postgres', name: 'PostgreSQL' },
		{ id: 'mysql', name: 'MySQL' }
	];

	// A step left halfway (Pulse restarted) or never reached isn't pending once the run is over.
	const stepStatus = (s: PreparationStep) =>
		active ? s.status : s.status === 'running' ? 'failed' : s.status === 'queued' ? 'skipped' : s.status;

	function fill(p: Omit<Preparation, 'proposal' | 'prepared' | 'run'>) {
		languages = p.languages_command ?? '';
		dependencies = p.dependencies_command ?? '';
		tests = p.test_command ?? '';
		databases = [...p.databases];
	}

	async function load() {
		try {
			prep = await api.preparation(project.id);
			error = '';
		} catch (err) {
			error = message(err);
		}
	}

	function edit() {
		if (prep) fill(prep);
		editing = true;
	}

	async function prepare(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			prep = await api.prepare(project.id, {
				languages_command: languages,
				dependencies_command: dependencies,
				test_command: tests,
				databases
			});
			editing = false;
			shown = '';
			onchange();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	async function cancel() {
		if (!run) return;
		busy = true;
		try {
			await api.cancelRun(run.id);
			await load();
		} catch (err) {
			error = message(err);
		} finally {
			busy = false;
		}
	}

	$effect(() => {
		load();
		const timer = setInterval(() => {
			if (active) load();
		}, 3000);
		return () => clearInterval(timer);
	});

	// Opens the output of the step that failed, once.
	const failedStep = $derived(active ? '' : (run?.steps.find((s) => s.status === 'failed')?.name ?? ''));
	$effect(() => {
		if (failedStep) shown = failedStep;
	});
</script>

{#if prep}
	<section class="card preparation">
		<div class="head">
			<strong>Preparation</strong>
			<StatusBadge {status} />
			{#if manages && !editing}
				<div class="actions">
					{#if active}
						<button type="button" disabled={busy} onclick={cancel}><Icon name="stop" size={14} /> Cancel</button>
					{:else}
						<button type="button" onclick={edit}>
							<Icon name={run ? 'refresh' : 'play'} size={14} />
							{run ? 'Prepare again' : 'Prepare'}
						</button>
					{/if}
				</div>
			{/if}
		</div>

		{#if !run && !editing}
			<p class="muted hint">
				Agents can work on this project, but its tests can't run until its languages and dependencies are installed.
			</p>
		{:else if run?.status === 'completed' && !tested}
			<p class="muted hint">Installed, but without a test command: agents' changes go to dev untested.</p>
		{/if}

		{#if editing}
			<form onsubmit={prepare}>
				{#if prep.proposal && !run}
					<p class="muted hint">Proposed from the files in the repository. Change what isn't right.</p>
				{/if}
				<label>Languages <textarea class="mono" rows="2" bind:value={languages} maxlength="2000" placeholder="mise install"></textarea></label>
				<label>Dependencies <textarea class="mono" rows="2" bind:value={dependencies} maxlength="2000" placeholder="npm ci"></textarea></label>
				<label>Tests <textarea class="mono" rows="2" bind:value={tests} maxlength="2000" placeholder="npm test"></textarea></label>
				<p class="muted hint">
					When the tests pass, Pulse runs them on every agent's changes before they go to dev.
				</p>
				<div class="databases">
					<span>Temporary databases</span>
					{#each engines as e (e.id)}
						<label class="check"><input type="checkbox" value={e.id} bind:group={databases} /> {e.name}</label>
					{/each}
				</div>
				{#if prep.proposal?.notes.length}
					<ul class="muted hint">
						{#each prep.proposal.notes as note (note)}<li>{note}</li>{/each}
					</ul>
				{/if}
				<div class="buttons">
					{#if run && prep.proposal}
						<button type="button" onclick={() => prep?.proposal && fill(prep.proposal)}>Use what's detected</button>
					{/if}
					<button type="button" onclick={() => (editing = false)}>Cancel</button>
					<button class="primary" disabled={busy}>Prepare</button>
				</div>
			</form>
		{:else if run}
			<ol class="steps">
				{#each run.steps as s (s.name)}
					<li>
						<div class="step">
							<StatusBadge status={stepStatus(s)} />
							<span>{titles[s.name]}</span>
							{#if s.started_at}<span class="muted time">{duration(s.started_at, s.finished_at ?? run.finished_at)}</span>{/if}
							{#if s.output}
								<button type="button" class="link" onclick={() => (shown = shown === s.name ? '' : s.name)}>
									{shown === s.name ? 'Hide' : 'Show'} output
								</button>
							{/if}
						</div>
						<code>{s.command}</code>
						{#if shown === s.name && s.output}<pre class="log">{s.output}</pre>{/if}
					</li>
				{/each}
			</ol>
			{#if run.error}<p class="error">{run.error}</p>{/if}
		{/if}
		{#if error}<p class="error">{error}</p>{/if}
	</section>
{/if}

<style>
	.preparation {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		margin-top: 0.75rem;
		padding: 0.75rem 1rem;
	}
	.head,
	.step,
	.databases,
	.buttons {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.6rem;
	}
	.actions {
		margin-left: auto;
	}
	.actions button {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		padding: 0.25rem 0.7rem;
		font-size: 0.85rem;
	}
	form {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
	}
	.buttons {
		justify-content: flex-end;
	}
	.mono,
	code {
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
		font-size: 0.8rem;
	}
	.databases,
	.step {
		font-size: 0.9rem;
	}
	.check {
		display: flex;
		flex-direction: row;
		align-items: center;
		gap: 0.4rem;
	}
	.check input {
		width: auto;
	}
	.steps {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		margin: 0;
		padding: 0;
		list-style: none;
	}
	.steps code {
		color: var(--muted);
		overflow-wrap: anywhere;
	}
	.time {
		font-size: 0.8rem;
	}
	.link {
		padding: 0;
		border: 0;
		background: none;
		color: var(--accent);
		font-size: 0.8rem;
	}
	.hint,
	.error {
		margin: 0;
		font-size: 0.85rem;
	}
	ul.hint {
		padding-left: 1.2rem;
	}
	.log {
		max-height: 20rem;
		margin: 0.4rem 0 0;
		padding: 0.75rem;
		overflow: auto;
		border-radius: 6px;
		background: var(--muted-bg);
		font-size: 0.75rem;
		white-space: pre-wrap;
		word-break: break-all;
	}
</style>
