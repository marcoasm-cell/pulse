<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type Chat, type Project } from '#lib/api.ts';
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
	let busy = $state(false);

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

	async function start(e: SubmitEvent) {
		e.preventDefault();
		busy = true;
		error = '';
		try {
			const chat = await api.createChat(form);
			goto(`/chats/${chat.id}`);
		} catch (err) {
			error = message(err);
			busy = false;
		}
	}

	// Enter sends, Shift+Enter is a new line.
	function onkeydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
			e.preventDefault();
			(e.currentTarget as HTMLTextAreaElement).form?.requestSubmit();
		}
	}
</script>

<div class="page-head">
	<div>
		<h1>Chat</h1>
		<p class="muted">
			Talk to the agent about a project without starting a run: it reads the code and answers, and
			changes nothing. Or pick “General” to talk about anything else.
		</p>
	</div>
</div>

{#if error}<p class="error">{error}</p>{/if}

<form class="card new" onsubmit={start}>
	<label>
		Project
		<select bind:value={form.project_id}>
			<option value={null}>General (no project)</option>
			{#each ready as p (p.id)}
				<option value={p.id}>{p.name}</option>
			{/each}
		</select>
	</label>
	<textarea
		rows="3"
		bind:value={form.message}
		required
		placeholder="Ask about the code, an idea, a bug… (Enter to send, Shift+Enter for a new line)"
		aria-label="Message"
		{onkeydown}
	></textarea>
	<div class="buttons">
		<button class="primary" disabled={busy || !form.message.trim()}>
			<Icon name="chat" size={16} /> Start chat
		</button>
	</div>
</form>

<h2>Conversations</h2>
<div class="card table-card">
	<table>
		<tbody>
			{#each chats as c (c.id)}
				<tr>
					<td>
						<a class="title" href="/chats/{c.id}">{c.title}</a>
						{#if c.replying}<span class="pulse-dot" title="The agent is replying"></span>{/if}
					</td>
					<td class="muted">{projectName(c.project_id)}</td>
					<td class="muted when">{timeAgo(c.updated_at)}</td>
				</tr>
			{:else}
				<tr>
					<td colspan="3" class="muted empty">{loaded ? 'No conversations yet.' : 'Loading…'}</td>
				</tr>
			{/each}
		</tbody>
	</table>
</div>

<style>
	.new {
		display: flex;
		flex-direction: column;
		gap: 0.6rem;
		margin-bottom: 1.5rem;
	}
	.new label {
		max-width: 20rem;
	}
	.new textarea {
		resize: vertical;
	}
	.buttons {
		display: flex;
		align-items: center;
		justify-content: flex-end;
		gap: 0.5rem;
	}
	.buttons button {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
	}
	h2 {
		margin-bottom: 0.75rem;
	}
	.title {
		font-weight: 600;
		text-decoration: none;
		overflow-wrap: anywhere;
	}
	.pulse-dot {
		display: inline-block;
		margin-left: 0.5rem;
		vertical-align: middle;
		color: var(--info);
	}
	.when {
		text-align: right;
		white-space: nowrap;
	}
	.empty {
		text-align: center;
		padding: 2rem;
	}
</style>
