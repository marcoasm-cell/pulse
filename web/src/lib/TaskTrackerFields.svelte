<!-- Picks the tracker project (Jira project, Trello board...) a project's tasks come from. -->
<script lang="ts">
	import { api, type TrackerProject, type TrackerSource } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import { trackerName } from '#lib/trackers.ts';

	interface Props {
		// '' = not linked to a tracker project.
		tracker: TrackerSource | '';
		trackerId: string;
		// The link already saved, kept selectable even if it's no longer listed.
		saved?: { task_tracker: TrackerSource | null; task_tracker_id: string | null };
	}

	let { tracker = $bindable(), trackerId = $bindable(), saved }: Props = $props();

	let connected = $state<TrackerSource[]>([]);
	let trackerProjects = $state<TrackerProject[]>([]);
	let loadingProjects = $state(false);
	let error = $state('');

	// The connected trackers, plus the saved one if it was since disconnected.
	const trackerOptions = $derived(
		saved?.task_tracker && !connected.includes(saved.task_tracker)
			? [...connected, saved.task_tracker]
			: connected
	);
	const projectOptions = $derived(
		saved?.task_tracker_id &&
			tracker === saved.task_tracker &&
			!trackerProjects.some((p) => p.id === saved.task_tracker_id)
			? [...trackerProjects, { id: saved.task_tracker_id, name: `${saved.task_tracker_id} (not found)` }]
			: trackerProjects
	);

	$effect(() => {
		api.integrations().then(
			(list) => (connected = list.map((i) => i.source)),
			() => {}
		);
	});

	$effect(() => {
		const source = tracker;
		trackerProjects = [];
		error = '';
		if (!source) return;
		loadingProjects = true;
		api
			.integrationProjects(source)
			.then(
				(list) => {
					if (tracker === source) trackerProjects = list;
				},
				(err) => {
					if (tracker === source) error = message(err);
				}
			)
			.finally(() => {
				if (tracker === source) loadingProjects = false;
			});
	});

	function changeTracker() {
		trackerId = tracker && tracker === saved?.task_tracker ? (saved.task_tracker_id ?? '') : '';
	}
</script>

<fieldset>
	<legend>Task tracker</legend>
	<label>
		Tracker
		<select bind:value={tracker} onchange={changeTracker}>
			<option value="">Not linked</option>
			{#each trackerOptions as source (source)}
				<option value={source}>{trackerName(source)}</option>
			{/each}
		</select>
	</label>
	{#if tracker}
		<label>
			Project
			<select bind:value={trackerId} required disabled={loadingProjects}>
				<option value="" disabled>{loadingProjects ? 'Loading…' : 'Choose a project'}</option>
				{#each projectOptions as p (p.id)}
					<option value={p.id}>{p.name}</option>
				{/each}
			</select>
		</label>
		{#if error}<p class="error">{error}</p>{/if}
	{:else if trackerOptions.length === 0}
		<p class="muted">Connect a tracker in <a href="/settings">Settings</a> to link this project to it.</p>
	{/if}
</fieldset>

<style>
	fieldset {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
		margin: 0;
		padding: 0;
		border: 0;
	}
	legend {
		margin-bottom: 0.5rem;
		padding: 0;
		font-weight: 600;
	}
	p {
		margin: 0;
	}
</style>
