<script lang="ts">
	// The chat input box: a textarea that grows with the text, with the send
	// (or stop, while the agent replies) button inside it, like an editor's
	// AI chat panel. Enter sends, Shift+Enter is a new line, Esc stops.
	import type { Snippet } from 'svelte';
	import Icon from '#lib/Icon.svelte';

	let {
		value = $bindable(''),
		placeholder = 'Message…',
		disabled = false,
		busy = false,
		replying = false,
		autofocus = false,
		onsubmit,
		onstop,
		context,
		actions
	}: {
		value?: string;
		placeholder?: string;
		// Sending is not possible (the button only; the text can still be written).
		disabled?: boolean;
		// The message is being sent.
		busy?: boolean;
		// The agent is replying: the send button becomes a stop button.
		replying?: boolean;
		autofocus?: boolean;
		onsubmit: () => void;
		onstop?: () => void;
		// Left of the footer: what the chat is about.
		context?: Snippet;
		// Right of the footer, before the send button.
		actions?: Snippet;
	} = $props();

	let textarea = $state<HTMLTextAreaElement>();
	const canSend = $derived(!disabled && !busy && !replying && value.trim().length > 0);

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
		if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
			e.preventDefault();
			if (canSend) onsubmit();
		} else if (e.key === 'Escape' && replying && onstop) {
			e.preventDefault();
			onstop();
		}
	}
</script>

<form class="composer" class:replying onsubmit={submit}>
	<textarea
		bind:this={textarea}
		bind:value
		rows="1"
		{placeholder}
		aria-label="Message"
		{onkeydown}
	></textarea>
	<div class="footer">
		<div class="context">{@render context?.()}</div>
		<span class="hint muted">
			{#if replying && onstop}<kbd>Esc</kbd> to stop{:else}<kbd>⏎</kbd> send · <kbd>⇧⏎</kbd> new line{/if}
		</span>
		{@render actions?.()}
		{#if replying && onstop}
			<button type="button" class="round stop" onclick={onstop} title="Stop the reply (Esc)" aria-label="Stop">
				<Icon name="stop" size={14} />
			</button>
		{:else}
			<button class="round send" disabled={!canSend} title="Send (Enter)" aria-label="Send">
				<Icon name="send" size={16} />
			</button>
		{/if}
	</div>
</form>

<style>
	.composer {
		display: flex;
		flex-direction: column;
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 12px;
		box-shadow: 0 4px 16px rgb(0 0 0 / 0.06);
		transition:
			border-color 0.15s,
			box-shadow 0.15s;
	}
	.composer:focus-within {
		border-color: var(--accent);
		box-shadow:
			0 0 0 3px color-mix(in srgb, var(--accent) 20%, transparent),
			0 4px 16px rgb(0 0 0 / 0.06);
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
	.footer {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		padding: 0.35rem 0.5rem 0.5rem 0.75rem;
		min-width: 0;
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
	.send:disabled {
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
	@media (max-width: 600px) {
		.hint {
			display: none;
		}
	}
</style>
