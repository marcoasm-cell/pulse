<!-- The images attached to a chat message, loaded when shown. -->
<script lang="ts">
	import { api } from './api';

	let { chatId, messageId, count }: { chatId: number; messageId: number; count: number } = $props();

	let urls = $state<string[]>([]);
	let failed = $state(false);

	// Primitives, so the chat's periodic refreshes don't load them again.
	const key = $derived(`${chatId}:${messageId}:${count}`);
	$effect(() => {
		const [chat, message, n] = key.split(':').map(Number);
		let loaded: string[] = [];
		let gone = false;
		failed = false;
		Promise.allSettled(Array.from({ length: n }, (_, i) => api.chatImage(chat, message, i))).then((results) => {
			loaded = results.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : []));
			if (gone) loaded.forEach((u) => URL.revokeObjectURL(u));
			else {
				urls = loaded;
				failed = loaded.length < n;
			}
		});
		return () => {
			gone = true;
			loaded.forEach((u) => URL.revokeObjectURL(u));
			urls = [];
		};
	});
</script>

<div class="images">
	{#each urls as url, i (url)}
		<a href={url} target="_blank" rel="noreferrer"><img src={url} alt="Image {i + 1} of the message" /></a>
	{/each}
	{#if failed}<span class="muted">{count === 1 ? 'The image' : 'Some images'} couldn't be loaded.</span>{/if}
</div>

<style>
	.images {
		display: flex;
		gap: 0.5rem;
		flex-wrap: wrap;
		margin-top: 0.5rem;
		font-size: 0.8rem;
	}
	img {
		display: block;
		max-width: 10rem;
		max-height: 7rem;
		border: 1px solid var(--border);
		border-radius: 6px;
	}
</style>
