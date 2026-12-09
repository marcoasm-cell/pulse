<script lang="ts" module>
	import type { RunImageInput, RunImageType } from './api';

	// An image attached to a prompt; `data` is a data: URL, shown as is and
	// accepted by the API.
	export type PromptImage = RunImageInput & { name: string };

	const TYPES: RunImageType[] = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'];
	// As in the API (AgentRunImage).
	const MAX_COUNT = 10;
	const MAX_BYTES = 10 * 1024 * 1024;
</script>

<script lang="ts">
	// A run prompt: a textarea where images can be pasted or dropped, a button
	// to pick them, and Ctrl/⌘/Shift+Enter to submit its form (queue the run).
	import Icon from './Icon.svelte';

	let {
		value = $bindable(''),
		images = $bindable([]),
		rows = 3,
		placeholder = 'What should the agent do?',
		label = 'Prompt',
		required = false,
		autofocus = false,
		onescape
	}: {
		value?: string;
		images?: PromptImage[];
		rows?: number;
		placeholder?: string;
		label?: string;
		required?: boolean;
		autofocus?: boolean;
		onescape?: () => void;
	} = $props();

	let error = $state('');
	let dragging = $state(false);
	let picker = $state<HTMLInputElement>();

	function read(file: File) {
		return new Promise<string>((resolve, reject) => {
			const reader = new FileReader();
			reader.onload = () => resolve(reader.result as string);
			reader.onerror = () => reject(reader.error);
			reader.readAsDataURL(file);
		});
	}

	async function add(files: Iterable<File>) {
		error = '';
		const added: PromptImage[] = [];
		for (const file of files) {
			if (!TYPES.includes(file.type as RunImageType)) {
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
		images = [...images, ...added];
	}

	function paste(e: ClipboardEvent) {
		const files = [...(e.clipboardData?.files ?? [])].filter((f) => f.type.startsWith('image/'));
		if (!files.length) return;
		// Text pastes as usual; only images are taken over.
		e.preventDefault();
		add(files);
	}

	function drop(e: DragEvent) {
		dragging = false;
		const files = [...(e.dataTransfer?.files ?? [])];
		if (!files.length) return;
		e.preventDefault();
		add(files);
	}

	function keydown(e: KeyboardEvent & { currentTarget: HTMLTextAreaElement }) {
		if (e.key === 'Enter' && (e.ctrlKey || e.metaKey || e.shiftKey) && !e.isComposing) {
			e.preventDefault();
			const form = e.currentTarget.form;
			// Not while the form's submit button is disabled (busy, nothing to send).
			const submit = form?.querySelector<HTMLButtonElement>('button:not([type="button"])');
			if (form && !submit?.disabled) form.requestSubmit();
		} else if (e.key === 'Escape' && onescape) {
			onescape();
		}
	}

	function remove(i: number) {
		images = images.filter((_, j) => j !== i);
	}
</script>

<div class="prompt" class:dragging>
	<!-- svelte-ignore a11y_autofocus -->
	<textarea
		{rows}
		{placeholder}
		{required}
		{autofocus}
		aria-label={label}
		bind:value
		onkeydown={keydown}
		onpaste={paste}
		ondragover={(e) => {
			if (e.dataTransfer?.types.includes('Files')) {
				e.preventDefault();
				dragging = true;
			}
		}}
		ondragleave={() => (dragging = false)}
		ondrop={drop}
	></textarea>
	<div class="bar">
		{#each images as image, i}
			<figure class="thumb">
				<img src={image.data} alt={image.name} title={image.name} />
				<button type="button" class="remove" title="Remove {image.name}" onclick={() => remove(i)}>
					<Icon name="x" size={12} />
				</button>
			</figure>
		{/each}
		<button type="button" class="attach" title="Attach images (or paste / drop them)" onclick={() => picker?.click()}>
			<Icon name="attach" size={14} /> Image
		</button>
		<span class="hint muted">Ctrl/Shift+Enter to queue</span>
		<input
			bind:this={picker}
			type="file"
			accept={TYPES.join(',')}
			multiple
			hidden
			onchange={(e) => {
				add([...(e.currentTarget.files ?? [])]);
				e.currentTarget.value = '';
			}}
		/>
	</div>
	{#if error}<p class="error">{error}</p>{/if}
</div>

<style>
	.prompt {
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	textarea {
		width: 100%;
		box-sizing: border-box;
		resize: vertical;
	}
	.dragging textarea {
		border-color: var(--accent);
		background: var(--accent-bg);
	}
	.bar {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		flex-wrap: wrap;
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
	.attach {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		padding: 0.25rem 0.6rem;
		font-size: 0.8rem;
	}
	.hint {
		margin-left: auto;
		font-size: 0.75rem;
	}
	.error {
		margin: 0;
	}
</style>
