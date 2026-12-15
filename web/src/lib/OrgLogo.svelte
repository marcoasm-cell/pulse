<script lang="ts" module>
	import { api, type Organization } from './api';

	// Loaded logos (blob: URLs) by organization and version, shared by every
	// place that shows one so each is only fetched once.
	const cache = new Map<string, Promise<string>>();

	function load(id: number, version: string) {
		const key = `${id}:${version}`;
		let url = cache.get(key);
		if (!url) {
			url = api.organizationLogo(id);
			url.catch(() => cache.delete(key));
			cache.set(key, url);
		}
		return url;
	}
</script>

<script lang="ts">
	import Icon from './Icon.svelte';

	// The organization's logo, or a building icon without one.
	let { org, size = 16 }: { org: Pick<Organization, 'id' | 'name' | 'logo_updated_at'>; size?: number } =
		$props();

	let src = $state<string | null>(null);

	const id = $derived(org.id);
	const version = $derived(org.logo_updated_at);
	$effect(() => {
		src = null;
		if (!version) return;
		let gone = false;
		load(id, version).then(
			(url) => !gone && (src = url),
			() => {}
		);
		return () => (gone = true);
	});
</script>

{#if src}
	<img class="logo" {src} alt="{org.name} logo" width={size} height={size} />
{:else}
	<Icon name="organization" {size} />
{/if}

<style>
	.logo {
		flex-shrink: 0;
		object-fit: contain;
		border-radius: 4px;
	}
</style>
