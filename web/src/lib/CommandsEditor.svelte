<!-- Edits a project's commands: a name and the command line each. -->
<script lang="ts">
	import type { ProjectCommand } from './api';

	let { commands = $bindable() }: { commands: ProjectCommand[] } = $props();

	function add() {
		commands = [...commands, { name: '', command: '' }];
	}

	function remove(i: number) {
		commands = commands.filter((_, j) => j !== i);
	}
</script>

<fieldset>
	<legend>Commands</legend>
	<p class="muted hint">
		Tests, lint, build…: anyone on the project can run them from its page. They run on the latest dev in a
		sandbox, with no tokens, and whatever they change is thrown away (ignored files like dependencies are kept).
	</p>
	{#each commands as c, i (i)}
		<div class="row">
			<input class="name" bind:value={c.name} required maxlength="40" placeholder="test" aria-label="Name" />
			<input class="line" bind:value={c.command} required maxlength="2000" placeholder="npm test" aria-label="Command line" />
			<button type="button" class="danger" onclick={() => remove(i)} aria-label="Remove {c.name || 'command'}">×</button>
		</div>
	{/each}
	{#if commands.length < 20}
		<div><button type="button" onclick={add}>+ Add command</button></div>
	{/if}
</fieldset>

<style>
	fieldset {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin: 0;
		padding: 0;
		border: 0;
		min-width: 0;
	}
	legend {
		margin-bottom: 0.25rem;
		padding: 0;
		font-weight: 600;
	}
	.hint {
		margin: 0;
		font-size: 0.75rem;
	}
	.row {
		display: flex;
		gap: 0.5rem;
		min-width: 0;
	}
	.name {
		flex: 0 0 8rem;
		min-width: 0;
	}
	.line {
		flex: 1;
		min-width: 0;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
	}
	button {
		padding: 0.3rem 0.75rem;
		font-size: 0.85rem;
	}
	@media (max-width: 480px) {
		.row {
			flex-wrap: wrap;
		}
		.name {
			flex: 1 1 100%;
		}
	}
</style>
