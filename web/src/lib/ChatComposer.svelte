<script lang="ts" module>
	export type ComposerMode = 'chat' | 'run';
</script>

<script lang="ts">
	// The chat input box: a textarea that grows with the text, with the send
	// (or stop, while the agent replies) button inside it, like an editor's
	// AI chat panel. Enter sends, Shift+Enter is a new line, Esc stops.
	//
	// With `modes`, a Chat / Run switch: in Run mode the same box (and text)
	// starts a run that carries out what was discussed. It changes colour and
	// button, and a run starts with Ctrl/⌘+Enter only (Enter is a new line), so
	// one isn't started by mistake.
	//
	// Images can be pasted, dropped or picked when `images` is bound.
	import type { Snippet } from 'svelte';
	import { untrack } from 'svelte';
	import { loadDraft, saveDraft } from './drafts';
	import Icon from './Icon.svelte';
	import { IMAGE_TYPES, readImages, type PromptImage } from './PromptInput.svelte';

	let {
		value = $bindable(''),
		images = $bindable(),
		mode = $bindable('chat'),
		modes = false,
		placeholder = 'Message…',
		disabled = false,
		disabledReason = '',
		busy = false,
		replying = false,
		autofocus = false,
		error = '',
		note = '',
		draftKey,
		onsubmit,
		onstop,
		context,
		actions
	}: {
		value?: string;
		// Attached images; without binding it, none can be attached.
		images?: PromptImage[];
		mode?: ComposerMode;
		// Shows the Chat / Run switch.
		modes?: boolean;
		placeholder?: string;
		// Sending is not possible (the button only; the text can still be written).
		disabled?: boolean;
		// The same, saying why (shown under the box).
		disabledReason?: string;
		// The message is being sent.
		busy?: boolean;
		// The agent is replying: the send button becomes a stop button.
		replying?: boolean;
		autofocus?: boolean;
		// What went wrong sending; shown under the box, where it's seen.
		error?: string;
		// What sending does (shown under the box).
		note?: string;
		// Keeps the unsent text in the browser under this key.
		draftKey?: string;
		onsubmit: () => void;
		onstop?: () => void;
		// Left of the footer: what the chat is about.
		context?: Snippet;
		// Right of the footer, before the send button.
		actions?: Snippet;
	} = $props();

	let textarea = $state<HTMLTextAreaElement>();
	let picker = $state<HTMLInputElement>();
	let dragging = $state(false);
	let imageError = $state('');
	// On a touch screen there's no Shift+Enter: Enter is a new line and the
	// button sends.
	let touch = $state(false);
	$effect(() => {
		const query = matchMedia('(pointer: coarse)');
		touch = query.matches;
		const change = () => (touch = query.matches);
		query.addEventListener('change', change);
		return () => query.removeEventListener('change', change);
	});

	const running = $derived(modes && mode === 'run');
	const withImages = $derived(images !== undefined);
	// A run's instructions are optional: it carries out what was discussed.
	const canSend = $derived(
		!disabled && !disabledReason && !busy && !replying && (running || value.trim().length > 0)
	);

	// A draft left from before, unless there's text already.
	$effect(() => {
		if (draftKey && untrack(() => !value)) value = loadDraft(draftKey);
	});
	$effect(() => {
		if (draftKey) saveDraft(draftKey, value);
	});

	// Grow with the text, up to a limit (then it scrolls).
	$effect(() => {
		void value;
		if (!textarea) return;
		textarea.style.height = 'auto';
		textarea.style.height = `${Math.min(textarea.scrollHeight, 320)}px`;
	});

	$effect(() => {
		if (autofocus) textarea?.focus();
	});

	function submit(e: SubmitEvent) {
		e.preventDefault();
		if (canSend) onsubmit();
	}

	function onkeydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && !e.isComposing && (e.ctrlKey || e.metaKey || (!e.shiftKey && !running && !touch))) {
			e.preventDefault();
			if (canSend) onsubmit();
		} else if (e.key === 'Escape' && replying && onstop) {
			e.preventDefault();
			onstop();
		}
	}

	function setMode(m: ComposerMode) {
		mode = m;
		textarea?.focus();
	}

	async function add(files: Iterable<File>) {
		if (!images) return;
		const read = await readImages(files, images);
		imageError = read.error;
		images = [...images, ...read.added];
	}

	function paste(e: ClipboardEvent) {
		if (!withImages) return;
		const files = [...(e.clipboardData?.files ?? [])].filter((f) => f.type.startsWith('image/'));
		if (!files.length) return;
		// Text pastes as usual; only images are taken over.
		e.preventDefault();
		add(files);
	}

	function drop(e: DragEvent) {
		dragging = false;
		if (!withImages) return;
		const files = [...(e.dataTransfer?.files ?? [])];
		if (!files.length) return;
		e.preventDefault();
		add(files);
	}
</script>

<div class="wrap">
	<form class="composer" class:replying class:running class:dragging onsubmit={submit}>
		<textarea
			bind:this={textarea}
			bind:value
			rows="1"
			enterkeyhint={running || touch ? 'enter' : 'send'}
			{placeholder}
			aria-label={running ? 'Run instructions' : 'Message'}
			{onkeydown}
			onpaste={paste}
			ondragover={(e) => {
				if (withImages && e.dataTransfer?.types.includes('Files')) {
					e.preventDefault();
					dragging = true;
				}
			}}
			ondragleave={() => (dragging = false)}
			ondrop={drop}
		></textarea>
		{#if images?.length}
			<div class="thumbs">
				{#each images as image, i}
					<figure class="thumb">
						<img src={image.data} alt={image.name} title={image.name} />
						<button
							type="button"
							class="remove"
							title="Remove {image.name}"
							onclick={() => (images = images?.filter((_, j) => j !== i))}
						>
							<Icon name="x" size={12} />
						</button>
					</figure>
				{/each}
			</div>
		{/if}
		<div class="footer">
			{#if modes}
				<div class="modes" role="radiogroup" aria-label="Mode">
					<button
						type="button"
						role="radio"
						aria-checked={mode === 'chat'}
						class:on={mode === 'chat'}
						title="Talk about the code: nothing is changed"
						onclick={() => setMode('chat')}
					>
						<Icon name="chat" size={13} /> Chat
					</button>
					<button
						type="button"
						role="radio"
						aria-checked={mode === 'run'}
						class:on={mode === 'run'}
						title="Have the agent carry out what you discussed"
						onclick={() => setMode('run')}
					>
						<Icon name="runs" size={13} /> Run
					</button>
				</div>
			{/if}
			{#if withImages}
				<button
					type="button"
					class="attach"
					title="Attach images (or paste / drop them)"
					aria-label="Attach images"
					onclick={() => picker?.click()}
				>
					<Icon name="attach" size={15} />
				</button>
				<input
					bind:this={picker}
					type="file"
					accept={IMAGE_TYPES.join(',')}
					multiple
					hidden
					onchange={(e) => {
						add([...(e.currentTarget.files ?? [])]);
						e.currentTarget.value = '';
					}}
				/>
			{/if}
			<div class="context">{@render context?.()}</div>
			<span class="hint muted">
				{#if replying && onstop}<kbd>Esc</kbd> to stop{:else if running}<kbd>Ctrl/⌘ ⏎</kbd> run · <kbd>⏎</kbd> new
					line{:else}<kbd>⏎</kbd> send · <kbd>⇧⏎</kbd> new line{/if}
			</span>
			{@render actions?.()}
			{#if replying && onstop}
				<button type="button" class="round stop" onclick={onstop} title="Stop the reply (Esc)" aria-label="Stop">
					<Icon name="stop" size={14} />
				</button>
			{:else if running}
				<button class="run-button" disabled={!canSend} title={disabledReason || 'Start the run (Ctrl/⌘+Enter)'}>
					<Icon name="runs" size={14} /> Run
				</button>
			{:else}
				<button class="round send" disabled={!canSend} title={disabledReason || 'Send (Enter)'} aria-label="Send">
					<Icon name="send" size={16} />
				</button>
			{/if}
		</div>
	</form>
	{#if error || imageError}
		<p class="below error" role="alert">{error || imageError}</p>
	{:else if disabledReason}
		<p class="below reason">{disabledReason}</p>
	{:else if note}
		<p class="below muted">{note}</p>
	{/if}
</div>

<style>
	.wrap {
		display: flex;
		flex-direction: column;
		gap: 0.35rem;
	}
	.composer {
		--mode: var(--accent);
		display: flex;
		flex-direction: column;
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 12px;
		box-shadow: 0 4px 16px rgb(0 0 0 / 0.06);
		transition:
			border-color 0.15s,
			box-shadow 0.15s,
			background 0.15s;
	}
	/* A run changes the code: the box says so. */
	.composer.running {
		--mode: var(--warn);
		border-color: color-mix(in srgb, var(--warn) 55%, var(--border));
		background: color-mix(in srgb, var(--warn-bg) 35%, var(--surface));
	}
	.composer:focus-within {
		border-color: var(--mode);
		box-shadow:
			0 0 0 3px color-mix(in srgb, var(--mode) 20%, transparent),
			0 4px 16px rgb(0 0 0 / 0.06);
	}
	.composer.dragging {
		border-color: var(--accent);
		background: var(--accent-bg);
	}
	textarea {
		border: none;
		background: transparent;
		resize: none;
		padding: 0.8rem 0.9rem 0.3rem;
		min-height: 2.8rem;
		line-height: 1.5;
	}
	textarea:focus {
		box-shadow: none;
	}
	.thumbs {
		display: flex;
		gap: 0.5rem;
		flex-wrap: wrap;
		padding: 0.4rem 0.9rem 0.2rem;
	}
	.thumb {
		position: relative;
		margin: 0;
	}
	.thumb img {
		display: block;
		width: 3.5rem;
		height: 3.5rem;
		object-fit: cover;
		border: 1px solid var(--border);
		border-radius: 6px;
	}
	.remove {
		position: absolute;
		top: -0.4rem;
		right: -0.4rem;
		display: inline-flex;
		padding: 0.1rem;
		border-radius: 999px;
	}
	.footer {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		padding: 0.35rem 0.5rem 0.5rem 0.75rem;
		min-width: 0;
	}
	.modes {
		display: inline-flex;
		flex: none;
		padding: 2px;
		border-radius: 8px;
		background: var(--muted-bg);
	}
	.modes button {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		padding: 0.2rem 0.55rem;
		border: none;
		border-radius: 6px;
		background: transparent;
		color: var(--muted);
		font-size: 0.78rem;
	}
	.modes button.on {
		background: var(--surface);
		color: var(--text);
		box-shadow: 0 1px 2px rgb(0 0 0 / 0.1);
	}
	.running .modes button.on {
		color: var(--warn);
		font-weight: 600;
	}
	.attach {
		display: grid;
		place-items: center;
		flex: none;
		width: 2rem;
		height: 2rem;
		padding: 0;
		border-color: transparent;
		background: transparent;
		color: var(--muted);
		border-radius: 8px;
	}
	.attach:hover {
		background: var(--muted-bg);
		color: var(--text);
	}
	.context {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		min-width: 0;
		margin-right: auto;
		font-size: 0.8rem;
	}
	.hint {
		font-size: 0.72rem;
		white-space: nowrap;
	}
	kbd {
		font: inherit;
		font-size: 0.7rem;
		padding: 0 0.3rem;
		border: 1px solid var(--border);
		border-radius: 4px;
		background: var(--muted-bg);
	}
	.round {
		display: grid;
		place-items: center;
		flex: none;
		width: 2rem;
		height: 2rem;
		padding: 0;
		border-radius: 8px;
	}
	.send {
		background: var(--accent);
		border-color: var(--accent);
		color: white;
	}
	.run-button {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		flex: none;
		height: 2rem;
		padding: 0 0.8rem;
		border-radius: 8px;
		background: var(--warn);
		border-color: var(--warn);
		color: var(--surface);
		font-weight: 600;
	}
	.send:disabled,
	.run-button:disabled {
		background: var(--muted-bg);
		border-color: var(--border);
		color: var(--muted);
		opacity: 1;
	}
	.stop {
		background: var(--text);
		border-color: var(--text);
		color: var(--surface);
	}
	.below {
		margin: 0;
		padding: 0 0.4rem;
		font-size: 0.78rem;
	}
	.reason {
		color: var(--warn);
	}
	@media (max-width: 600px) {
		.hint {
			display: none;
		}
		/* 16px keeps iOS from zooming in on focus; leave room for the keyboard. */
		textarea {
			font-size: 16px;
			padding: 0.7rem 0.8rem 0.25rem;
			max-height: 40dvh;
		}
		/* What the chat is about on its own line, the switch and buttons under it. */
		.footer {
			flex-wrap: wrap;
			row-gap: 0.4rem;
			padding: 0.3rem 0.4rem 0.4rem 0.6rem;
		}
		.context {
			order: -1;
			flex-basis: 100%;
			margin-right: 0;
			overflow: hidden;
		}
		.context:empty {
			display: none;
		}
		.footer > :last-child {
			margin-left: auto;
		}
		/* Bigger touch targets. */
		.modes button {
			padding: 0.35rem 0.75rem;
			font-size: 0.85rem;
		}
		.attach,
		.round {
			width: 2.5rem;
			height: 2.5rem;
		}
		.run-button {
			height: 2.5rem;
		}
	}
</style>
