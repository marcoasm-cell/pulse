<script lang="ts" module>
	import type { RunImageInput, RunImageType } from './api';

	// An image attached to a prompt; `data` is a data: URL, shown as is and
	// accepted by the API.
	export type PromptImage = RunImageInput & { name: string };

	export const IMAGE_TYPES: RunImageType[] = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'];
	// As in the API (AgentRunImage).
	const MAX_COUNT = 10;
	const MAX_BYTES = 10 * 1024 * 1024;

	function read(file: File) {
		return new Promise<string>((resolve, reject) => {
			const reader = new FileReader();
			reader.onload = () => resolve(reader.result as string);
			reader.onerror = () => reject(reader.error);
			reader.readAsDataURL(file);
		});
	}

	// The files that can be attached after `images`, and the error for those
	// that can't (only the last one).
	export async function readImages(
		files: Iterable<File>,
		images: PromptImage[]
	): Promise<{ added: PromptImage[]; error: string }> {
		let error = '';
		const added: PromptImage[] = [];
		for (const file of files) {
			if (!IMAGE_TYPES.includes(file.type as RunImageType)) {
				error = `${file.name || 'That file'} isn't a PNG, JPEG, GIF or WebP image.`;
			} else if (file.size > MAX_BYTES) {
				error = `${file.name || 'That image'} is over ${MAX_BYTES / 1024 / 1024} MB.`;
			} else if (images.length + added.length >= MAX_COUNT) {
				error = `At most ${MAX_COUNT} images.`;
				break;
			} else {
				added.push({
					name: file.name || `pasted-${images.length + added.length + 1}`,
					content_type: file.type as RunImageType,
					data: await read(file)
				});
			}
		}
		return { added, error };
	}
</script>

<script lang="ts">
	// A run prompt, in the same kind of box as the chat's: a textarea that grows
	// with the text, where images can be pasted or dropped, with the images, the
	// options (`controls`) and the submit button inside it, and under it what
	// queuing it does or why it can't be queued. Ctrl/⌘+Enter submits,
	// Shift+Enter is a new line (as is Enter), Esc calls `onescape`.
	import type { Snippet } from 'svelte';
	import { untrack } from 'svelte';
	import { loadDraft, saveDraft } from './drafts';
	import Icon from './Icon.svelte';

	let {
		value = $bindable(''),
		images = $bindable([]),
		rows = 2,
		placeholder = 'What should the agent do?',
		label = 'Prompt',
		autofocus = false,
		submitLabel = 'Queue run',
		icon = 'runs',
		busy = false,
		disabledReason = '',
		note = '',
		allowImages = true,
		draftKey,
		draftDefault = '',
		onsubmit,
		oncancel,
		onescape,
		controls
	}: {
		value?: string;
		images?: PromptImage[];
		// The height it starts at, in lines; it grows with the text.
		rows?: number;
		placeholder?: string;
		label?: string;
		autofocus?: boolean;
		submitLabel?: string;
		icon?: 'runs' | 'check' | 'reply';
		// Being submitted.
		busy?: boolean;
		// Why it can't be submitted (shown instead of `note`); empty when it can.
		disabledReason?: string;
		// What submitting it does.
		note?: string;
		allowImages?: boolean;
		// Keeps the unsent text in the browser under this key.
		draftKey?: string;
		// Text that isn't kept as a draft: what the prompt is filled with.
		draftDefault?: string;
		onsubmit: () => void;
		// Shows a Cancel button.
		oncancel?: () => void;
		onescape?: () => void;
		// Options, next to the attach button (agent, model, project…).
		controls?: Snippet;
	} = $props();

	let error = $state('');
	let dragging = $state(false);
	let picker = $state<HTMLInputElement>();
	let textarea = $state<HTMLTextAreaElement>();

	const empty = $derived(value.trim() === '');
	const canSubmit = $derived(!busy && !disabledReason && !empty);

	// A draft left from before, unless there's text already (a prompt from a link).
	$effect(() => {
		if (draftKey && untrack(() => !value)) value = loadDraft(draftKey);
	});
	// The prompt it starts with (a task's) isn't a draft.
	$effect(() => {
		if (draftKey) saveDraft(draftKey, value === draftDefault ? '' : value);
	});

	// Grow with the text, up to a limit (then it scrolls).
	$effect(() => {
		void value;
		if (!textarea) return;
		textarea.style.height = 'auto';
		textarea.style.height = `${Math.min(textarea.scrollHeight + 2, 360)}px`;
	});

	async function add(files: Iterable<File>) {
		if (!allowImages) return;
		const read = await readImages(files, images);
		error = read.error;
		images = [...images, ...read.added];
	}

	function paste(e: ClipboardEvent) {
		if (!allowImages) return;
		const files = [...(e.clipboardData?.files ?? [])].filter((f) => f.type.startsWith('image/'));
		if (!files.length) return;
		// Text pastes as usual; only images are taken over.
		e.preventDefault();
		add(files);
	}

	function drop(e: DragEvent) {
		dragging = false;
		if (!allowImages) return;
		const files = [...(e.dataTransfer?.files ?? [])];
		if (!files.length) return;
		e.preventDefault();
		add(files);
	}

	function submit(e: SubmitEvent) {
		e.preventDefault();
		if (canSubmit) onsubmit();
	}

	function keydown(e: KeyboardEvent) {
		if (e.key === 'Enter' && (e.ctrlKey || e.metaKey) && !e.isComposing) {
			e.preventDefault();
			if (canSubmit) onsubmit();
		} else if (e.key === 'Escape' && (onescape || oncancel)) {
			e.preventDefault();
			(onescape ?? oncancel)?.();
		}
	}

	function remove(i: number) {
		images = images.filter((_, j) => j !== i);
	}
</script>

<form class="prompt" class:dragging onsubmit={submit}>
	<div class="box">
		<!-- svelte-ignore a11y_autofocus -->
		<textarea
			bind:this={textarea}
			{rows}
			{placeholder}
			{autofocus}
			aria-label={label}
			bind:value
			onkeydown={keydown}
			onpaste={paste}
			ondragover={(e) => {
				if (allowImages && e.dataTransfer?.types.includes('Files')) {
					e.preventDefault();
					dragging = true;
				}
			}}
			ondragleave={() => (dragging = false)}
			ondrop={drop}
		></textarea>
		{#if images.length}
			<div class="thumbs">
				{#each images as image, i}
					<figure class="thumb">
						<img src={image.data} alt={image.name} title={image.name} />
						<button type="button" class="remove" title="Remove {image.name}" onclick={() => remove(i)}>
							<Icon name="x" size={12} />
						</button>
					</figure>
				{/each}
			</div>
		{/if}
		<div class="footer">
			{#if allowImages}
				<button
					type="button"
					class="attach"
					title="Attach images (or paste / drop them)"
					aria-label="Attach images"
					onclick={() => picker?.click()}
				>
					<Icon name="attach" size={15} />
				</button>
			{/if}
			<div class="controls">{@render controls?.()}</div>
			<span class="hint muted"><kbd>Ctrl/⌘ ⏎</kbd> {submitLabel.toLowerCase()} · <kbd>⇧⏎</kbd> new line</span>
			{#if oncancel}
				<button type="button" class="cancel" onclick={oncancel}>Cancel</button>
			{/if}
			<button
				class="submit"
				disabled={!canSubmit}
				title={disabledReason || (empty ? 'Write a prompt first' : `${submitLabel} (Ctrl/⌘+Enter)`)}
			>
				<Icon name={icon} size={14} />
				{submitLabel}
			</button>
		</div>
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
	</div>
	{#if error}
		<p class="error small">{error}</p>
	{:else if disabledReason}
		<p class="reason small">{disabledReason}</p>
	{:else if note}
		<p class="muted small">{note}</p>
	{/if}
</form>

<style>
	.prompt {
		display: flex;
		flex-direction: column;
		gap: 0.35rem;
		min-width: 0;
	}
	.box {
		display: flex;
		flex-direction: column;
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 12px;
		transition:
			border-color 0.15s,
			box-shadow 0.15s;
	}
	.box:focus-within {
		border-color: var(--accent);
		box-shadow: 0 0 0 3px color-mix(in srgb, var(--accent) 20%, transparent);
	}
	.dragging .box {
		border-color: var(--accent);
		background: var(--accent-bg);
	}
	textarea {
		width: 100%;
		box-sizing: border-box;
		border: none;
		background: transparent;
		resize: none;
		padding: 0.75rem 0.9rem 0.3rem;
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
		gap: 0.45rem;
		padding: 0.35rem 0.5rem 0.5rem 0.5rem;
		min-width: 0;
		flex-wrap: wrap;
	}
	.attach {
		display: grid;
		place-items: center;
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
	.controls {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		min-width: 0;
		margin-right: auto;
		flex-wrap: wrap;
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
	.cancel {
		padding: 0.35rem 0.7rem;
		font-size: 0.85rem;
	}
	.submit {
		display: inline-flex;
		align-items: center;
		gap: 0.35rem;
		padding: 0.35rem 0.8rem;
		font-size: 0.85rem;
		border-radius: 8px;
		background: var(--accent);
		border-color: var(--accent);
		color: white;
	}
	.submit:disabled {
		background: var(--muted-bg);
		border-color: var(--border);
		color: var(--muted);
		opacity: 1;
	}
	.small {
		margin: 0;
		padding: 0 0.3rem;
		font-size: 0.78rem;
	}
	.reason {
		color: var(--warn);
	}
	@media (max-width: 600px) {
		.hint {
			display: none;
		}
	}
</style>
