<!-- Picks the git host whose token a project's HTTPS repository is cloned, pulled and pushed with. -->
<script lang="ts">
	import { untrack } from 'svelte';
	import { api, type GitHost } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import { repoHost } from '#lib/gitHosts.ts';

	interface Props {
		repoUrl: string;
		// null = none (a public repository, or an SSH URL).
		value: number | null;
		// Picks the first connection for the repository's host whenever the URL
		// moves to another host (new projects); off to keep the saved choice.
		pickDefault?: boolean;
	}

	let { repoUrl, value = $bindable(), pickDefault = false }: Props = $props();

	let hosts = $state<GitHost[] | null>(null);
	let error = $state('');

	const host = $derived(repoHost(repoUrl));
	const options = $derived(host && hosts ? hosts.filter((h) => h.host === host) : []);

	$effect(() => {
		api.gitHosts().then(
			(list) => (hosts = list),
			(err) => (error = message(err))
		);
	});

	// Only when the host or the list changes, so choosing "None" sticks.
	$effect(() => {
		const list = options;
		if (!pickDefault || !hosts) return;
		untrack(() => {
			if (!list.some((h) => h.id === value)) value = list[0]?.id ?? null;
		});
	});
</script>

{#if host}
	<label>
		Git host
		{#if options.length}
			<select bind:value>
				{#each options as h (h.id)}
					<option value={h.id}>{h.name}</option>
				{/each}
				<option value={null}>None (public repository)</option>
			</select>
			<span class="muted hint">Its token is used for every clone, pull and push, whoever starts the run.</span>
		{:else if hosts}
			<span class="muted hint">
				No git host connected for {host}. Connect one in <a href="/settings">Settings</a>, or leave it for a
				public repository.
			</span>
		{/if}
		{#if error}<span class="error">{error}</span>{/if}
	</label>
{/if}

<style>
	.hint {
		font-size: 0.75rem;
		font-weight: 400;
	}
</style>
