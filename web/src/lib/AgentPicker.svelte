<script lang="ts" module>
	import { api, type ModelInfo, type Provider, type Settings } from './api';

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

	// The models to suggest for each provider, loaded once; [] if they can't be.
	const models: Partial<Record<Provider, Promise<ModelInfo[]>>> = {};
	export function loadModels(provider: Provider) {
		return (models[provider] ??= api.models(provider).catch(() => {
			delete models[provider];
			return [];
		}));
	}
	// After the lists are edited in the settings.
	export function forgetModels() {
		for (const p of Object.keys(models) as Provider[]) delete models[p];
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

	// The models set in the settings for the provider the run will use. A model
	// not in the list (e.g. a queued run's) stays as an option so it isn't lost.
	const modelProvider = $derived(provider || defaultProvider);
	let suggestions = $state<ModelInfo[]>([]);
	$effect(() => {
		const p = modelProvider;
		suggestions = [];
		if (!p) return;
		loadModels(p).then((list) => {
			if (p === modelProvider) suggestions = list;
		});
	});
</script>

<span class="picker">
	{#if !modelOnly}
		<select
			bind:value={provider}
			onchange={() => (model = '')}
			{disabled}
			aria-label="Agent"
			title="The agent that does the run"
		>
			<option value="">{defaultProvider ? PROVIDER_NAMES[defaultProvider] : 'Default agent'}</option>
			{#each Object.entries(PROVIDER_NAMES) as [id, name] (id)}
				{#if id !== defaultProvider}<option value={id}>{name}</option>{/if}
			{/each}
		</select>
	{/if}
	<select class="model" bind:value={model} {disabled} aria-label="Model" title="The model; the default if none is chosen">
		<option value="">{modelPlaceholder}</option>
		{#if model && !suggestions.some((m) => m.id === model)}
			<option value={model}>{model}</option>
		{/if}
		{#each suggestions as m (m.id)}<option value={m.id}>{m.name}</option>{/each}
	</select>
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
		max-width: 11rem;
		text-overflow: ellipsis;
	}
</style>
