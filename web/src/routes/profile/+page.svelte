<script lang="ts">
	import { api } from '#lib/api.ts';
	import { initials, message } from '#lib/format.ts';
	import { session } from '#lib/session.svelte.ts';

	let name = $state(session.user?.name ?? '');
	let saving = $state(false);
	let saved = $state(false);
	let error = $state('');

	let pw = $state({ current: '', next: '', confirm: '' });
	let pwSaving = $state(false);
	let pwSaved = $state(false);
	let pwError = $state('');

	async function saveProfile(e: SubmitEvent) {
		e.preventDefault();
		saving = true;
		saved = false;
		error = '';
		try {
			session.setUser(await api.updateMe({ name }));
			saved = true;
		} catch (err) {
			error = message(err);
		} finally {
			saving = false;
		}
	}

	async function changePassword(e: SubmitEvent) {
		e.preventDefault();
		pwSaved = false;
		pwError = '';
		if (pw.next !== pw.confirm) {
			pwError = "The new passwords don't match";
			return;
		}
		pwSaving = true;
		try {
			await api.updateMe({ current_password: pw.current, new_password: pw.next });
			pw = { current: '', next: '', confirm: '' };
			pwSaved = true;
		} catch (err) {
			pwError = message(err);
		} finally {
			pwSaving = false;
		}
	}
</script>

<div class="page-head">
	<div>
		<h1>Profile</h1>
		<p class="muted">Your name and password.</p>
	</div>
</div>

{#if session.user}
	<section class="card">
		<div class="identity">
			<span class="avatar big">{initials(session.user.name)}</span>
			<div>
				<strong>{session.user.name}</strong>
				<span class="muted">{session.user.email}{session.user.admin ? ' · admin' : ''}</span>
			</div>
		</div>
		<form onsubmit={saveProfile}>
			<label>Name <input bind:value={name} required oninput={() => (saved = false)} /></label>
			<label>
				Email
				<input value={session.user.email} disabled />
				<span class="muted hint">Ask an admin to change your email.</span>
			</label>
			{#if error}<p class="error">{error}</p>{/if}
			<div class="buttons">
				{#if saved}<span class="ok">✓ Saved</span>{/if}
				<button class="primary" disabled={saving || name.trim() === session.user.name}>Save</button>
			</div>
		</form>
	</section>

	<section class="card">
		<h2>Change password</h2>
		<form onsubmit={changePassword}>
			<label>
				Current password
				<input type="password" bind:value={pw.current} required autocomplete="current-password" />
			</label>
			<label>
				New password
				<input type="password" bind:value={pw.next} required minlength="8" autocomplete="new-password" />
			</label>
			<label>
				Confirm new password
				<input type="password" bind:value={pw.confirm} required minlength="8" autocomplete="new-password" />
			</label>
			{#if pwError}<p class="error">{pwError}</p>{/if}
			<div class="buttons">
				{#if pwSaved}<span class="ok">✓ Password changed</span>{/if}
				<button class="primary" disabled={pwSaving}>Change password</button>
			</div>
		</form>
	</section>
{/if}

<style>
	section {
		max-width: 36rem;
		padding: 1.5rem;
		margin-bottom: 1rem;
	}
	.identity {
		display: flex;
		align-items: center;
		gap: 1rem;
		padding-bottom: 1.25rem;
		margin-bottom: 1.25rem;
		border-bottom: 1px solid var(--border);
	}
	.identity div {
		display: flex;
		flex-direction: column;
	}
	.avatar.big {
		width: 3.25rem;
		height: 3.25rem;
		font-size: 1.1rem;
	}
	h2 {
		margin-bottom: 1rem;
	}
	form {
		display: flex;
		flex-direction: column;
		gap: 1rem;
	}
	.hint {
		font-size: 0.75rem;
		font-weight: 400;
	}
	.buttons {
		display: flex;
		align-items: center;
		justify-content: flex-end;
		gap: 0.75rem;
	}
	.ok {
		color: var(--ok);
		font-size: 0.85rem;
		font-weight: 600;
	}
	p {
		margin: 0;
	}
</style>
