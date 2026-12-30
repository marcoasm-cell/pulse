<script lang="ts">
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { untrack } from 'svelte';
	import { api, type Chat, type Project } from '#lib/api.ts';
	import ChatComposer, { type ComposerMode } from '#lib/ChatComposer.svelte';
	import { duration, message, timeAgo } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';
	import { markdown } from '#lib/markdown.ts';
	import MessageImages from '#lib/MessageImages.svelte';
	import type { PromptImage } from '#lib/PromptInput.svelte';
	import RunItem from '#lib/RunItem.svelte';
	import { runNote } from '#lib/runs.ts';

	const id = $derived(Number(page.params.id));

	let chat = $state<Chat | null>(null);
	let project = $state<Project | null>(null);
	let error = $state('');
	let draft = $state('');
	let images = $state<PromptImage[]>([]);
	let sending = $state(false);
	let renaming = $state(false);
	let title = $state('');
	let end = $state<HTMLElement>();
	let now = $state(Date.now());
	let atBottom = $state(true);
	let copied = $state<number | null>(null);
	// Chat, or Run: the same box starts a run from the conversation.
	let mode = $state<ComposerMode>('chat');
	// For a general chat: the project the run works on.
	let projects = $state<Project[]>([]);
	let runProject = $state<number | null>(null);

	const messages = $derived(chat?.messages ?? []);
	const agent = $derived(chat?.provider === 'gemini' ? 'Gemini' : 'Claude Code');
	const general = $derived(chat?.project_id === null);
	// The project a run would work on.
	const target = $derived(general ? projects.find((p) => p.id === runProject) : project);

	// Why the message (or the run) can't be sent; empty when it can. While the
	// agent replies, the button stops it instead.
	const disabledReason = $derived.by(() => {
		if (!chat) return '';
		if (project && project.status === 'cloning') return 'The project is still cloning: you can go on once it is ready.';
		if (project && project.status === 'failed') return "The project's clone failed: re-clone it from its page to go on.";
		if (chat.running) return 'A run started from this chat is in progress: the conversation goes on once it is over.';
		if (mode === 'run' && general && runProject === null)
			return projects.length ? 'Pick the project to run on.' : 'No project is ready to run on.';
		return '';
	});
	const runInfo = $derived(
		`${runNote(target, agent)} Everyone in the project sees these instructions and the run's output, not the chat.${
			general ? ' The chat is about that project from then on.' : ''
		}`
	);

	async function load() {
		try {
			chat = await api.chat(id);
			project = chat.project_id === null ? null : await api.project(chat.project_id);
		} catch (err) {
			error = message(err);
		}
	}

	// The reply is written in the background: poll until it's done. And the
	// project, while it's cloning, so the chat unblocks without a reload.
	$effect(() => {
		load();
		const timer = setInterval(async () => {
			try {
				if (chat?.replying || chat?.running) chat = await api.chat(id);
				if (project?.status === 'cloning') project = await api.project(project.id);
			} catch (err) {
				error = message(err);
			}
		}, 2000);
		return () => clearInterval(timer);
	});

	// A general chat's run needs a project: the ready ones, once Run is picked.
	$effect(() => {
		if (mode !== 'run' || !general) return;
		untrack(loadProjects);
	});

	async function loadProjects() {
		try {
			projects = (await api.projects()).filter((p) => p.status === 'ready');
			if (!projects.some((p) => p.id === runProject)) runProject = projects[0]?.id ?? null;
		} catch (err) {
			error = message(err);
		}
	}

	// Tick the "Thinking… 12s" timer while the agent replies.
	$effect(() => {
		if (!chat?.replying) return;
		const timer = setInterval(() => (now = Date.now()), 1000);
		return () => clearInterval(timer);
	});

	// Keep the latest message in view when one is added or a reply arrives, unless
	// the user scrolled up to read.
	const last = $derived(messages.at(-1));
	const lastKey = $derived(`${messages.length}:${last?.status}:${last?.run?.status}:${last?.content.length}`);
	let first = true;
	$effect(() => {
		void lastKey;
		if (!messages.length) return;
		if (first || untrack(() => atBottom)) end?.scrollIntoView({ block: 'end', behavior: first ? 'instant' : 'smooth' });
		first = false;
	});

	function onscroll() {
		atBottom = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 120;
	}

	function submit() {
		if (mode === 'run') startRun();
		else send();
	}

	async function send() {
		if (!chat || !draft.trim()) return;
		sending = true;
		error = '';
		const text = draft;
		const attached = images;
		draft = '';
		images = [];
		atBottom = true;
		try {
			chat = await api.sendChatMessage(chat.id, text, attached);
		} catch (err) {
			draft = text;
			images = attached;
			error = message(err);
		} finally {
			sending = false;
		}
	}

	// What's written becomes the run's instructions (optional).
	async function startRun() {
		if (!chat) return;
		sending = true;
		error = '';
		atBottom = true;
		try {
			const wasGeneral = chat.project_id === null;
			chat = await api.runChat(chat.id, {
				instructions: draft,
				project_id: wasGeneral ? (runProject ?? undefined) : undefined,
				images
			});
			draft = '';
			images = [];
			mode = 'chat';
			if (wasGeneral) await load();
		} catch (err) {
			error = message(err);
		} finally {
			sending = false;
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

	async function copy(text: string, messageId: number) {
		try {
			await navigator.clipboard.writeText(text);
			copied = messageId;
			setTimeout(() => copied === messageId && (copied = null), 1500);
		} catch {
			error = 'Could not copy to the clipboard.';
		}
	}

	// The code blocks in the replies have a Copy button (see markdown.ts).
	async function onclick(e: MouseEvent) {
		const button = (e.target as HTMLElement).closest('button.copy-code');
		const code = button?.closest('.code-block')?.querySelector('code');
		if (!button || !code) return;
		try {
			await navigator.clipboard.writeText(code.textContent ?? '');
			button.textContent = 'Copied';
			setTimeout(() => (button.textContent = 'Copy'), 1500);
		} catch {
			error = 'Could not copy to the clipboard.';
		}
	}

	function startRename() {
		title = chat?.title ?? '';
		renaming = true;
	}
</script>

<svelte:window {onscroll} />

<div class="chat">
	<header class="top">
		<a class="back" href="/chats" title="All conversations" aria-label="All conversations">
			<Icon name="chevron" size={16} />
		</a>
		<div class="head">
			{#if chat && renaming}
				<form class="rename" onsubmit={rename}>
					<!-- svelte-ignore a11y_autofocus -->
					<input
						bind:value={title}
						required
						maxlength="120"
						aria-label="Title"
						autofocus
						onkeydown={(e) => e.key === 'Escape' && (renaming = false)}
					/>
					<button type="button" onclick={() => (renaming = false)}>Cancel</button>
					<button class="primary">Save</button>
				</form>
			{:else if chat}
				<button class="title" onclick={startRename} title="Rename">{chat.title}</button>
				<p class="muted sub">
					{agent}{chat.model ? ` · ${chat.model}` : ''} · started {timeAgo(chat.created_at)}
				</p>
			{/if}
		</div>
		{#if chat && !renaming}
			<div class="tools">
				<button class="ghost" onclick={startRename} title="Rename" aria-label="Rename">
					<Icon name="edit" size={16} />
				</button>
				<button class="ghost danger" onclick={remove} disabled={chat.replying || chat.running} title="Delete" aria-label="Delete">
					<Icon name="trash" size={16} />
				</button>
			</div>
		{/if}
	</header>

	<!-- Once the chat is shown, errors are shown under its input box. -->
	{#if error && !chat}<p class="error banner">{error}</p>{/if}

	{#if chat}
		<!-- svelte-ignore a11y_click_events_have_key_events a11y_no_noninteractive_element_interactions -->
		<ol class="messages" {onclick}>
			{#each messages as m (m.id)}
				<li class="msg {m.role} fade-up">
					{#if m.role === 'user'}
						<div class="user-box">
							<div class="text">{m.content}</div>
							{#if m.image_count}<MessageImages chatId={m.chat_id} messageId={m.id} count={m.image_count} />{/if}
						</div>
					{:else if m.run}
						<ul class="run-card">
							<RunItem run={m.run} onchange={load} inChat />
						</ul>
						{#if m.content}<div class="md">{@html markdown(m.content)}</div>{/if}
						{#if m.run.status === 'failed' && m.run.error}
							<p class="notice error">{m.run.error}</p>
						{/if}
					{:else if m.status === 'pending'}
						<!-- The reply so far, as the agent writes it. -->
						<div class="assistant-row">
							<span class="dot thinking"></span>
							<div class="body">
								{#if m.content}<div class="md">{@html markdown(m.content)}</div>{/if}
								<div class="thinking-text" class:writing={!!m.content}>
									<span class="shimmer">{m.content ? 'Writing…' : 'Thinking…'}</span>
									<span class="muted">{duration(m.created_at, null, now)}</span>
								</div>
							</div>
						</div>
					{:else}
						<div class="assistant-row">
							<span class="dot" class:failed={m.status === 'failed'} class:cancelled={m.status === 'cancelled'}></span>
							<div class="body">
								{#if m.content}<div class="md">{@html markdown(m.content)}</div>{/if}
								{#if m.status === 'failed'}
									<p class="notice error">{m.error ?? 'The reply failed.'}</p>
								{:else if m.status === 'cancelled'}
									<p class="notice muted">Interrupted.</p>
								{:else if !m.content}
									<p class="notice muted">Nothing to show: no output, or its run was deleted.</p>
								{/if}
							</div>
						</div>
					{/if}
					<div class="meta">
						<span class="muted" title={new Date(m.created_at).toLocaleString()}>
							{timeAgo(m.created_at)}{#if m.role === 'assistant' && m.finished_at} · {duration(m.created_at, m.finished_at)}{/if}
						</span>
						{#if m.content && m.status !== 'pending'}
							<button class="ghost mini" onclick={() => copy(m.content, m.id)} title="Copy message">
								<Icon name={copied === m.id ? 'check' : 'copy'} size={13} />
								{copied === m.id ? 'Copied' : 'Copy'}
							</button>
						{/if}
					</div>
				</li>
			{/each}
		</ol>
		<div bind:this={end}></div>

		<div class="dock">
			{#if !atBottom}
				<button class="jump" onclick={() => end?.scrollIntoView({ block: 'end', behavior: 'smooth' })} aria-label="Jump to the latest message">
					<Icon name="down" size={16} />
				</button>
			{/if}
			<ChatComposer
				bind:value={draft}
				bind:images
				bind:mode
				modes
				draftKey="chat-{chat.id}"
				placeholder={chat.replying
					? `${agent} is replying…`
					: chat.running
						? 'You can go on once the run finishes…'
						: mode === 'run'
							? 'What to implement (optional: what you discussed; the first line is the commit message)'
							: `Reply to ${agent}…`}
				{disabledReason}
				busy={sending}
				replying={chat.replying}
				autofocus
				{error}
				note={mode === 'run' ? runInfo : ''}
				onsubmit={submit}
				onstop={stop}
			>
				{#snippet context()}
					{#if mode === 'run' && general}
						<label class="chip picker" title="The project the run works on">
							<Icon name="projects" size={13} />
							<select bind:value={runProject} aria-label="Project to run on">
								{#each projects as p (p.id)}<option value={p.id}>{p.name}</option>{/each}
							</select>
						</label>
					{:else if project}
						<a class="chip" href="/projects/{project.id}" title="This chat reads this project's code">
							<Icon name="projects" size={13} />
							{project.name}
						</a>
					{:else if general}
						<span class="chip"><Icon name="chat" size={13} /> General</span>
					{/if}
					<span class="chip muted">{agent}</span>
				{/snippet}
			</ChatComposer>
		</div>
	{:else if !error}
		<p class="muted loading">Loading…</p>
	{/if}
</div>

<style>
	.chat {
		max-width: 52rem;
		margin: 0 auto;
	}

	/* Header */
	.top {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		padding-bottom: 0.9rem;
		margin-bottom: 1.25rem;
		border-bottom: 1px solid var(--border);
	}
	.back {
		display: grid;
		place-items: center;
		flex: none;
		width: 2rem;
		height: 2rem;
		border-radius: 8px;
		color: var(--muted);
		transform: scaleX(-1);
	}
	.back:hover {
		background: var(--muted-bg);
		color: var(--text);
	}
	.head {
		flex: 1;
		min-width: 0;
	}
	.title {
		display: block;
		max-width: 100%;
		padding: 0;
		border: none;
		background: none;
		font-size: 1.15rem;
		font-weight: 700;
		letter-spacing: -0.01em;
		text-align: left;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
		cursor: text;
	}
	.sub {
		margin: 0;
		font-size: 0.8rem;
	}
	.rename {
		display: flex;
		gap: 0.5rem;
	}
	.rename input {
		flex: 1;
		min-width: 0;
		font-weight: 700;
	}
	.tools {
		display: flex;
		gap: 0.25rem;
	}
	.ghost {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		border-color: transparent;
		background: transparent;
		color: var(--muted);
		padding: 0.4rem;
	}
	.ghost:not(:disabled):hover {
		border-color: transparent;
		background: var(--muted-bg);
		color: var(--text);
	}
	.ghost.danger:not(:disabled):hover {
		background: var(--err-bg);
		color: var(--err);
	}
	.banner {
		margin: 0 0 1rem;
	}
	.loading {
		text-align: center;
		padding: 3rem 0;
	}

	/* Messages */
	.messages {
		list-style: none;
		margin: 0 0 1.5rem;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 1.4rem;
	}
	.msg {
		display: flex;
		flex-direction: column;
		gap: 0.25rem;
		min-width: 0;
	}
	.user-box {
		padding: 0.65rem 0.9rem;
		border: 1px solid var(--border);
		border-radius: 10px;
		background: var(--muted-bg);
	}
	.text {
		white-space: pre-wrap;
		overflow-wrap: anywhere;
		line-height: 1.55;
	}
	.assistant-row {
		display: flex;
		gap: 0.7rem;
		min-width: 0;
	}
	/* The timeline dot, as in an editor's agent panel. */
	.dot {
		flex: none;
		width: 0.5rem;
		height: 0.5rem;
		margin-top: 0.55rem;
		border-radius: 50%;
		background: var(--ok);
	}
	.dot.failed {
		background: var(--err);
	}
	.dot.cancelled {
		background: var(--muted);
	}
	.dot.thinking {
		background: var(--accent);
		animation: blink 1s ease-in-out infinite;
	}
	@keyframes blink {
		50% {
			opacity: 0.25;
		}
	}
	.thinking-text {
		display: flex;
		gap: 0.6rem;
		align-items: baseline;
	}
	.thinking-text.writing {
		margin-top: 0.5rem;
		font-size: 0.85rem;
	}
	.shimmer {
		font-weight: 500;
		background: linear-gradient(90deg, var(--muted) 30%, var(--text) 50%, var(--muted) 70%);
		background-size: 200% 100%;
		background-clip: text;
		-webkit-background-clip: text;
		color: transparent;
		animation: shimmer 2s linear infinite;
	}
	@keyframes shimmer {
		from {
			background-position: 100% 0;
		}
		to {
			background-position: -100% 0;
		}
	}
	.body {
		flex: 1;
		min-width: 0;
	}
	.notice {
		margin: 0.3rem 0 0;
		font-size: 0.85rem;
	}
	.meta {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		min-height: 1.5rem;
		font-size: 0.72rem;
	}
	.msg.user .meta {
		justify-content: flex-end;
	}
	.msg.assistant .meta {
		padding-left: 1.2rem;
	}
	.mini {
		padding: 0.1rem 0.35rem;
		font-size: 0.72rem;
		opacity: 0;
	}
	.msg:hover .mini,
	.mini:focus-visible {
		opacity: 1;
	}
	@media (hover: none) {
		.mini {
			opacity: 1;
		}
	}

	/* Rendered Markdown of the replies. */
	.md {
		line-height: 1.6;
		overflow-wrap: anywhere;
	}
	.md :global(:first-child) {
		margin-top: 0;
	}
	.md :global(:last-child) {
		margin-bottom: 0;
	}
	.md :global(p),
	.md :global(ul),
	.md :global(ol),
	.md :global(blockquote),
	.md :global(.code-block),
	.md :global(.table) {
		margin: 0 0 0.75rem;
	}
	.md :global(:is(h3, h4, h5, h6)) {
		margin: 1.1rem 0 0.5rem;
		font-size: 1rem;
	}
	.md :global(h3) {
		font-size: 1.1rem;
	}
	.md :global(ul),
	.md :global(ol) {
		padding-left: 1.4rem;
	}
	.md :global(li + li) {
		margin-top: 0.2rem;
	}
	.md :global(li > :is(ul, ol)) {
		margin: 0.2rem 0 0;
	}
	.md :global(code) {
		font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
		font-size: 0.86em;
		padding: 0.1rem 0.3rem;
		border-radius: 4px;
		background: var(--muted-bg);
	}
	.md :global(.code-block) {
		border: 1px solid var(--border);
		border-radius: 8px;
		overflow: hidden;
	}
	.md :global(.code-head) {
		display: flex;
		align-items: center;
		justify-content: space-between;
		padding: 0.2rem 0.4rem 0.2rem 0.75rem;
		font-size: 0.72rem;
		color: var(--muted);
		background: var(--muted-bg);
		border-bottom: 1px solid var(--border);
	}
	.md :global(.copy-code) {
		padding: 0.1rem 0.45rem;
		font-size: 0.72rem;
		border-color: transparent;
		background: transparent;
		color: var(--muted);
	}
	.md :global(.copy-code:hover) {
		color: var(--text);
	}
	.md :global(pre) {
		margin: 0;
		border-radius: 0;
		white-space: pre;
		word-break: normal;
		overflow-x: auto;
		max-height: 32rem;
	}
	.md :global(pre code) {
		padding: 0;
		background: none;
		font-size: 0.82rem;
	}
	.md :global(blockquote) {
		padding: 0.1rem 0 0.1rem 0.9rem;
		border-left: 3px solid var(--border);
		color: var(--muted);
	}
	.md :global(hr) {
		border: none;
		border-top: 1px solid var(--border);
		margin: 1rem 0;
	}
	.md :global(.table) {
		overflow-x: auto;
		border: 1px solid var(--border);
		border-radius: 8px;
	}
	.md :global(th),
	.md :global(td) {
		padding: 0.4rem 0.7rem;
		font-size: 0.88rem;
	}
	.md :global(th) {
		text-transform: none;
		letter-spacing: 0;
		background: var(--muted-bg);
	}

	/* The input, stuck to the bottom of the window. */
	.dock {
		position: sticky;
		bottom: 0;
		padding: 0.5rem 0 1rem;
		background: linear-gradient(transparent, var(--bg) 1.25rem);
	}
	.jump {
		position: absolute;
		top: -2.4rem;
		left: 50%;
		translate: -50% 0;
		display: grid;
		place-items: center;
		width: 2.2rem;
		height: 2.2rem;
		padding: 0;
		border-radius: 50%;
		box-shadow: 0 2px 8px rgb(0 0 0 / 0.12);
	}
	.chip {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		min-width: 0;
		max-width: 14rem;
		padding: 0.15rem 0.5rem;
		border-radius: 999px;
		background: var(--muted-bg);
		color: var(--text);
		text-decoration: none;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.chip.muted {
		color: var(--muted);
	}
	a.chip:hover {
		color: var(--accent);
	}
	.picker select {
		width: auto;
		min-width: 0;
		padding: 0;
		border: none;
		background: transparent;
		font-size: inherit;
	}
	.picker select:focus {
		box-shadow: none;
	}
	/* A run started from the chat. */
	.run-card {
		margin: 0 0 0.5rem;
		padding: 0;
		border: 1px solid var(--border);
		border-radius: 10px;
		overflow: hidden;
		background: var(--surface);
	}
</style>
