<script lang="ts" module>
	import { api, type Provider, type Settings } from './api';

	export const PROVIDER_NAMES: Record<Provider, string> = { claude_code: 'Claude Code', gemini: 'Gemini' };

	// The user's defaults, loaded once for every picker on the page.
	let defaults: Promise<Settings | null> | null = null;
	function loadDefaults() {
		defaults ??= api.settings().catch(() => {
			defaults = null;
			return null;
		});
		return defaults;
	}
</script>

<script lang="ts">
	// Which agent and model a run uses. Empty means the user's settings (or, for
	// a follow-up, its parent's), as the API does.
	let {
		provider = $bindable(''),
		model = $bindable(''),
		// Only the model can change (a queued run keeps its agent).
		modelOnly = false,
		disabled = false,
		inherited
	}: {
		provider?: Provider | '';
		model?: string;
		modelOnly?: boolean;
		disabled?: boolean;
		// What empty means instead of the settings: a follow-up's parent run.
		inherited?: { provider: Provider | null; model: string | null };
	} = $props();

	let settings = $state<Settings | null>(null);
	$effect(() => {
		if (!inherited) loadDefaults().then((s) => (settings = s));
	});

	const defaultProvider = $derived(inherited ? inherited.provider : (settings?.provider ?? null));
	const defaultModel = $derived(inherited ? inherited.model : (settings?.model ?? null));
	// The default model only applies to the default provider.
	const modelPlaceholder = $derived(
		defaultModel && (provider === '' || provider === defaultProvider) ? defaultModel : 'Default model'
	);
</script>

<span class="picker">
	{#if !modelOnly}
		<select bind:value={provider} {disabled} aria-label="Agent" title="The agent that does the run">
			<option value="">{defaultProvider ? PROVIDER_NAMES[defaultProvider] : 'Default agent'}</option>
			{#each Object.entries(PROVIDER_NAMES) as [id, name] (id)}
				{#if id !== defaultProvider}<option value={id}>{name}</option>{/if}
			{/each}
		</select>
	{/if}
	<input
		class="model"
		bind:value={model}
		{disabled}
		placeholder={modelPlaceholder}
		aria-label="Model"
		title="The model, e.g. claude-sonnet-5-5; empty for the default"
		size="14"
		onkeydown={(e) => {
			// Not a way to submit the prompt's form by mistake.
			if (e.key === 'Enter') e.preventDefault();
		}}
	/>
</span>

<style>
	.picker {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		min-width: 0;
	}
	select,
	.model {
		width: auto;
		min-width: 0;
		padding: 0.2rem 0.45rem;
		font-size: 0.78rem;
		border-radius: 6px;
		background: var(--muted-bg);
	}
	.model {
		width: 9.5rem;
	}
</style>
