<script lang="ts">
	import { untrack } from 'svelte';
	import type { UserInput } from './api';

	// Shared by the new/edit user pages; an empty password leaves it unchanged on edit.
	let {
		value,
		editing = false,
		busy = false,
		onsubmit
	}: { value: UserInput; editing?: boolean; busy?: boolean; onsubmit: (u: UserInput) => void } =
		$props();

	// Edits a copy; the parent re-keys the form to load another user.
	let form = $state(
		untrack(() => ({ name: value.name, email: value.email, admin: value.admin, password: '' }))
	);

	function submit(e: SubmitEvent) {
		e.preventDefault();
		const { password, ...rest } = form;
		onsubmit(password ? { ...rest, password } : rest);
	}
</script>

<form class="card" onsubmit={submit}>
	{#if !editing}
		<p class="muted hint">
			Someone who already has a Pulse account is just added to this organization by their email;
			name and password are only needed for new accounts.
		</p>
	{/if}
	<label>Email <input type="email" bind:value={form.email} required /></label>
	<label>Name <input bind:value={form.name} required={editing} /></label>
	<label>
		{editing ? 'New password' : 'Password'}
		<input
			type="password"
			bind:value={form.password}
			minlength="6"
			placeholder={editing ? 'Leave empty to keep the current one' : 'At least 6 characters'}
			autocomplete="new-password"
		/>
	</label>
	<label class="check">
		<input type="checkbox" bind:checked={form.admin} /> Admin of this organization (sees every project and manages users)
	</label>
	<div class="buttons">
		<a class="button" href="/users">Cancel</a>
		<button class="primary" disabled={busy}>{editing ? 'Save changes' : 'Add user'}</button>
	</div>
</form>

<style>
	form {
		display: flex;
		flex-direction: column;
		gap: 1rem;
		max-width: 32rem;
		padding: 1.5rem;
	}
	.hint {
		margin: 0;
		font-size: 0.85rem;
	}
	.buttons {
		display: flex;
		justify-content: flex-end;
		gap: 0.5rem;
	}
</style>
