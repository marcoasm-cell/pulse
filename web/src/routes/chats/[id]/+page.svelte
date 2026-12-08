<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { api, type Chat, type Project } from '#lib/api.ts';
	import { duration, message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';

	const id = $derived(Number(page.params.id));

	let chat = $state<Chat | null>(null);
	let project = $state<Project | null>(null);
	let error = $state('');
	let draft = $state('');
	let sending = $state(false);
	let renaming = $state(false);
	let title = $state('');
	let end = $state<HTMLElement>();

	const messages = $derived(chat?.messages ?? []);

	async function load() {
		try {
			chat = await api.chat(id);
			project = chat.project_id === null ? null : await api.project(chat.project_id);
		} catch (err) {
			error = message(err);
		}
	}

	// The reply is written in the background: poll until it's done.
	$effect(() => {
		load();
		const timer = setInterval(async () => {
			if (!chat?.replying) return;
			try {
				chat = await api.chat(id);
			} catch (err) {
				error = message(err);
			}
		}, 2000);
		return () => clearInterval(timer);
	});

	// Keep the latest message in view (only when one is added, not on every poll).
	const count = $derived(messages.length);
	$effect(() => {
		if (count) end?.scrollIntoView({ block: 'end' });
	});

	async function send(e: SubmitEvent) {
		e.preventDefault();
		if (!chat || !draft.trim()) return;
		sending = true;
		error = '';
		try {
			chat = await api.sendChatMessage(chat.id, draft);
			draft = '';
		} catch (err) {
			error = message(err);
		} finally {
			sending = false;
		}
	}

	// Enter sends, Shift+Enter is a new line.
	function onkeydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
			e.preventDefault();
			(e.currentTarget as HTMLTextAreaElement).form?.requestSubmit();
		}
	}

	async function stop() {
		if (!chat) return;
		try {
			chat = await api.cancelChat(chat.id);
		} catch (err) {
			error = message(err);
		}
	}

	async function rename(e: SubmitEvent) {
		e.preventDefault();
		if (!chat) return;
		try {
			const renamed = await api.renameChat(chat.id, title);
			chat = { ...chat, title: renamed.title };
			renaming = false;
		} catch (err) {
			error = message(err);
		}
	}

	async function remove() {
		if (!chat || !confirm(`Delete the chat “${chat.title}”?`)) return;
		try {
			await api.deleteChat(chat.id);
			goto('/chats');
		} catch (err) {
			error = message(err);
		}
	}
</script>

<div class="page-head">
	<div class="head">
		<a href="/chats">← Chat</a>
		{#if chat}
			{#if renaming}
				<form class="rename" onsubmit={rename}>
					<input bind:value={title} required maxlength="120" aria-label="Title" />
					<button type="button" onclick={() => (renaming = false)}>Cancel</button>
					<button class="primary">Save</button>
				</form>
			{:else}
				<h1>{chat.title}</h1>
				<p class="muted sub">
					{#if project}<a href="/projects/{project.id}">{project.name}</a> ·{:else if chat.project_id === null}General ·{/if}
					{chat.provider === 'gemini' ? 'Gemini' : 'Claude Code'}{chat.model ? ` (${chat.model})` : ''} · started
					{timeAgo(chat.created_at)}
				</p>
			{/if}
		{/if}
	</div>
	{#if chat && !renaming}
		<div class="actions">
			<button onclick={() => ((title = chat?.title ?? ''), (renaming = true))}>
				<Icon name="edit" size={16} /> Rename
			</button>
			<button class="danger" onclick={remove} disabled={chat.replying}>Delete</button>
		</div>
	{/if}
</div>

{#if error}<p class="error">{error}</p>{/if}

{#if chat}
	<ol class="messages">
		{#each messages as m (m.id)}
			<li class={m.role}>
				{#if m.status === 'pending'}
					<div class="bubble pending">
						<span class="pulse-dot"></span> Thinking… {duration(m.created_at, null)}
						<button class="stop" onclick={stop}><Icon name="stop" size={12} /> Stop</button>
					</div>
				{:else}
					<div class="bubble" class:failed={m.status === 'failed'}>
						{#if m.content}<div class="text">{m.content}</div>{/if}
						{#if m.status === 'failed'}<p class="error small">{m.error ?? 'The reply failed.'}</p>{/if}
						{#if m.status === 'cancelled'}<p class="muted small">Stopped.</p>{/if}
					</div>
				{/if}
				<span class="muted when">{timeAgo(m.created_at)}</span>
			</li>
		{/each}
	</ol>
	<div bind:this={end}></div>

	<form class="card compose" onsubmit={send}>
		<textarea
			rows="3"
			bind:value={draft}
			placeholder={chat.replying ? 'Wait for the reply…' : 'Message (Enter to send, Shift+Enter for a new line)'}
			aria-label="Message"
			{onkeydown}
		></textarea>
		<div class="buttons">
			{#if project && project.status !== 'ready'}
				<span class="muted small">The project is {project.status}.</span>
			{/if}
			{#if chat.project_id !== null}
				<a class="button" href="/runs?{new URLSearchParams({ project: String(chat.project_id), prompt: draft })}" title="Queue a run with this message instead">
					<Icon name="runs" size={16} /> Run instead
				</a>
			{/if}
			<button
				class="primary"
				disabled={sending || chat.replying || !draft.trim() || (chat.project_id !== null && project?.status !== 'ready')}
			>
				<Icon name="chat" size={16} /> Send
			</button>
		</div>
	</form>
{/if}

<style>
	.head {
		flex: 1;
		min-width: 0;
	}
	h1 {
		margin: 0.25rem 0;
		overflow-wrap: anywhere;
	}
	.sub {
		margin: 0;
	}
	.actions,
	.rename {
		display: flex;
		gap: 0.5rem;
	}
	.rename {
		margin-top: 0.5rem;
	}
	.rename input {
		flex: 1;
		font-size: 1.1rem;
		font-weight: 700;
	}
	.actions button,
	.buttons button,
	.buttons .button,
	.stop {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
	}
	.messages {
		list-style: none;
		margin: 0 0 1rem;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.9rem;
	}
	.messages li {
		display: flex;
		flex-direction: column;
		gap: 0.2rem;
		max-width: min(52rem, 90%);
	}
	.messages li.user {
		align-self: flex-end;
		align-items: flex-end;
	}
	.bubble {
		padding: 0.7rem 0.9rem;
		border-radius: 10px;
		border: 1px solid var(--border);
		background: var(--surface);
		min-width: 0;
	}
	.user .bubble {
		background: var(--accent-bg);
		border-color: transparent;
	}
	.bubble.failed {
		border-color: var(--err);
	}
	.pending {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		color: var(--info);
	}
	.stop {
		margin-left: 0.5rem;
		padding: 0.1rem 0.5rem;
		font-size: 0.75rem;
	}
	.text {
		white-space: pre-wrap;
		overflow-wrap: anywhere;
		line-height: 1.55;
	}
	.small {
		font-size: 0.8rem;
		margin: 0.3rem 0 0;
	}
	.when {
		font-size: 0.72rem;
	}
	.compose {
		position: sticky;
		bottom: 1rem;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.compose textarea {
		resize: vertical;
	}
	.buttons {
		display: flex;
		align-items: center;
		justify-content: flex-end;
		gap: 0.5rem;
	}
</style>
