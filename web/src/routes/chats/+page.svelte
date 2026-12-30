<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type Chat, type Project } from '#lib/api.ts';
	import ChatComposer from '#lib/ChatComposer.svelte';
	import type { PromptImage } from '#lib/PromptInput.svelte';
	import { saveDraft } from '#lib/drafts.ts';
	import { message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';

	let chats = $state<Chat[]>([]);
	let projects = $state<Project[]>([]);
	let loaded = $state(false);
	let error = $state('');
	// A project page's "Chat" links here with the project; otherwise a general
	// chat (project_id null), about no project.
	let form = $state<{ project_id: number | null; message: string }>({
		project_id: Number(page.url.searchParams.get('project')) || null,
		message: ''
	});
	let images = $state<PromptImage[]>([]);
	let busy = $state(false);
	let filter = $state('');

	async function load() {
		try {
			[chats, projects] = await Promise.all([api.chats(), api.projects()]);
			loaded = true;
		} catch (err) {
			error = message(err);
		}
	}

	$effect(() => {
		load();
	});

	const ready = $derived(projects.filter((p) => p.status === 'ready'));
	$effect(() => {
		if (loaded && form.project_id !== null && !ready.some((p) => p.id === form.project_id)) form.project_id = null;
	});
	const projectName = (id: number | null) =>
		id === null ? 'General' : (projects.find((p) => p.id === id)?.name ?? `#${id}`);

	const shown = $derived.by(() => {
		const q = filter.trim().toLowerCase();
		if (!q) return chats;
		return chats.filter((c) => `${c.title} ${projectName(c.project_id)}`.toLowerCase().includes(q));
	});

	const suggestions = $derived(
		form.project_id === null
			? ['Explain a concept to me', 'Help me write a commit message', 'Review this idea']
			: ['How is this project structured?', 'Where would I add a new feature?', 'Are there any obvious bugs?']
	);

	async function start() {
		busy = true;
		error = '';
		try {
			const chat = await api.createChat({ ...form, images });
			form.message = '';
			saveDraft('new-chat', '');
			goto(`/chats/${chat.id}`);
		} catch (err) {
			error = message(err);
			busy = false;
		}
	}
</script>

<div class="wrap">
	<div class="intro">
		<span class="badge"><Icon name="chat" size={22} /></span>
		<h1>What can I help with?</h1>
		<p class="muted">
			Ask the agent about a project: it reads the code and answers, without changing anything. Or
			pick “General” to talk about anything else.
		</p>
	</div>

	{#if error}<p class="error">{error}</p>{/if}

	<ChatComposer
		bind:value={form.message}
		bind:images
		placeholder={form.project_id === null ? 'Ask anything…' : `Ask about ${projectName(form.project_id)}…`}
		{busy}
		draftKey="new-chat"
		autofocus
		onsubmit={start}
	>
		{#snippet context()}
			<label class="picker" title="What the chat is about">
				<Icon name={form.project_id === null ? 'chat' : 'projects'} size={13} />
				<select bind:value={form.project_id} aria-label="Project">
					<option value={null}>General</option>
					{#each ready as p (p.id)}
						<option value={p.id}>{p.name}</option>
					{/each}
				</select>
			</label>
		{/snippet}
	</ChatComposer>

	<div class="suggestions">
		{#each suggestions as s (s)}
			<button type="button" onclick={() => (form.message = s)}>{s}</button>
		{/each}
	</div>

	<div class="list-head">
		<h2>Recent conversations</h2>
		{#if chats.length > 5}
			<input type="search" bind:value={filter} placeholder="Search…" aria-label="Search conversations" />
		{/if}
	</div>
	<ul class="list">
		{#each shown as c (c.id)}
			<li>
				<a href="/chats/{c.id}">
					<Icon name={c.project_id === null ? 'chat' : 'projects'} size={15} />
					<span class="title">{c.title}</span>
					{#if c.replying}<span class="pulse-dot" title="The agent is replying"></span>{/if}
					<span class="muted project">{projectName(c.project_id)}</span>
					<span class="muted when">{timeAgo(c.updated_at)}</span>
				</a>
			</li>
		{:else}
			<li class="muted empty">
				{#if !loaded}Loading…{:else if filter}No conversation matches.{:else}No conversations yet.{/if}
			</li>
		{/each}
	</ul>
</div>

<style>
	.wrap {
		max-width: 46rem;
		margin: 0 auto;
	}
	.intro {
		text-align: center;
		margin: 1.5rem 0 1.5rem;
	}
	.badge {
		display: inline-grid;
		place-items: center;
		width: 2.8rem;
		height: 2.8rem;
		margin-bottom: 0.75rem;
		border-radius: 12px;
		background: var(--accent-bg);
		color: var(--accent);
	}
	.intro p {
		max-width: 34rem;
		margin: 0.4rem auto 0;
	}
	.picker {
		flex-direction: row;
		align-items: center;
		gap: 0.3rem;
		padding-left: 0.5rem;
		border-radius: 999px;
		background: var(--muted-bg);
		font-weight: 500;
		font-size: 0.8rem;
		color: var(--muted);
	}
	.picker select {
		max-width: 14rem;
		padding: 0.15rem 0.4rem 0.15rem 0;
		border: none;
		background: transparent;
		font-size: 0.8rem;
		color: var(--text);
	}
	.picker select:focus {
		box-shadow: none;
	}
	.suggestions {
		display: flex;
		flex-wrap: wrap;
		justify-content: center;
		gap: 0.5rem;
		margin: 0.9rem 0 2.5rem;
	}
	.suggestions button {
		padding: 0.3rem 0.75rem;
		border-radius: 999px;
		font-size: 0.82rem;
		color: var(--muted);
	}
	.suggestions button:hover {
		color: var(--text);
	}
	.list-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: 1rem;
		margin-bottom: 0.5rem;
	}
	.list-head input {
		max-width: 14rem;
		padding: 0.3rem 0.6rem;
		font-size: 0.85rem;
	}
	.list {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	.list a {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		padding: 0.6rem 0.7rem;
		border-radius: 8px;
		color: var(--text);
		text-decoration: none;
	}
	.list a:hover {
		background: var(--muted-bg);
	}
	.list a :global(svg) {
		flex: none;
		color: var(--muted);
	}
	.title {
		flex: 1;
		min-width: 0;
		font-weight: 500;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.pulse-dot {
		color: var(--info);
	}
	.project,
	.when {
		flex: none;
		font-size: 0.8rem;
		white-space: nowrap;
	}
	.project {
		max-width: 10rem;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.when {
		min-width: 4.5rem;
		text-align: right;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
	@media (max-width: 600px) {
		.project {
			display: none;
		}
	}
</style>
