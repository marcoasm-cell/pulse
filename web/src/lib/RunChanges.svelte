<!-- What a run changed: its commit's files and their diffs, loaded when shown. -->
<script lang="ts">
	import { api, type RunDiff } from './api';
	import { diffRows } from './diff';
	import { message } from './format';

	let { runId, projectId }: { runId: number; projectId: number } = $props();

	// The project's files as the run left them.
	const filesAt = (sha: string, file?: string) =>
		`/projects/${projectId}/files?${new URLSearchParams({ ...(file && { file }), ref: sha })}`;

	let diff = $state<RunDiff | null>(null);
	let error = $state('');

	// The parent passes `run.id` of a `run` object the periodic refreshes replace,
	// so the prop is re-read each time; a derived only changes when the id does,
	// so the diff isn't cleared and reloaded on every refresh.
	const currentId = $derived(runId);
	$effect(() => {
		const id = currentId;
		diff = null;
		error = '';
		api.runDiff(id).then(
			(d) => {
				if (id === runId) diff = d;
			},
			(err) => {
				if (id === runId) error = message(err);
			}
		);
	});

	// A few files open by default; with more, just the list.
	const openByDefault = $derived((diff?.files.length ?? 0) <= 3);

	const statusLabel = { added: 'A', deleted: 'D', renamed: 'R', modified: 'M' } as const;
	const siteName = (url: string) => {
		const host = new URL(url).hostname;
		return host === 'github.com' ? 'GitHub' : host === 'gitlab.com' ? 'GitLab' : host;
	};
</script>

<section class="changes">
	{#if error}
		<p class="error">{error}</p>
	{:else if !diff}
		<p class="muted">Loading changes…</p>
	{:else}
		<div class="summary">
			<strong>Changes</strong>
			<span class="muted">{diff.files.length} {diff.files.length === 1 ? 'file' : 'files'}</span>
			<span class="add">+{diff.additions}</span>
			<span class="del">−{diff.deletions}</span>
			<a class="browse" href={filesAt(diff.commit_sha)}>Browse files</a>
			{#if diff.url}
				<a class="site" href={diff.url} target="_blank" rel="noopener noreferrer">View on {siteName(diff.url)} ↗</a>
			{/if}
		</div>
		{#each diff.files as file (file.path)}
			<details class="file" open={openByDefault}>
				<summary>
					<span class="status {file.status}" title={file.status}>{statusLabel[file.status]}</span>
					<span class="path">
						{#if file.old_path}<span class="muted">{file.old_path} →</span>{/if}
						{file.path}
					</span>
					<span class="add">+{file.additions}</span>
					<span class="del">−{file.deletions}</span>
					{#if file.status !== 'deleted'}
						<a class="open" href={filesAt(diff.commit_sha, file.path)} title="Open the whole file at this commit">Open</a>
					{/if}
				</summary>
				{#if file.binary}
					<p class="muted note">Binary file.</p>
				{:else if file.too_large}
					<p class="muted note">Diff too large to show.</p>
				{:else if file.patch}
					{@const rows = diffRows(file.patch)}
					{#if rows.length}
						<div class="scroll">
							<table>
								<tbody>
									{#each rows as row, i (i)}
										<tr class={row.kind}>
											{#if row.kind === 'hunk'}
												<td class="hunk-text" colspan="3">{row.text}</td>
											{:else}
												<td class="no">{row.old ?? ''}</td>
												<td class="no">{row.new ?? ''}</td>
												<td class="code"
													><span class="sign">{row.kind === 'add' ? '+' : row.kind === 'del' ? '−' : ' '}</span
													>{row.text}</td
												>
											{/if}
										</tr>
									{/each}
								</tbody>
							</table>
						</div>
					{:else}
						<p class="muted note">No content changes.</p>
					{/if}
				{/if}
			</details>
		{/each}
	{/if}
</section>

<style>
	.changes {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		min-width: 0;
	}
	.summary {
		display: flex;
		flex-wrap: wrap;
		align-items: baseline;
		gap: 0.6rem;
		font-size: 0.85rem;
	}
	.browse {
		margin-left: auto;
	}
	.open {
		font-size: 0.75rem;
	}
	.add {
		color: var(--ok);
	}
	.del {
		color: var(--err);
	}
	.file {
		border: 1px solid var(--border);
		border-radius: 6px;
		overflow: hidden;
	}
	summary {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		padding: 0.4rem 0.6rem;
		background: var(--muted-bg);
		font-size: 0.8rem;
		cursor: pointer;
	}
	.path {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
	}
	.status {
		flex: none;
		width: 1.3rem;
		text-align: center;
		border-radius: 4px;
		font-size: 0.7rem;
		font-weight: 700;
		background: var(--info-bg);
		color: var(--info);
	}
	.status.added {
		background: var(--ok-bg);
		color: var(--ok);
	}
	.status.deleted {
		background: var(--err-bg);
		color: var(--err);
	}
	.note {
		margin: 0;
		padding: 0.5rem 0.75rem;
		font-size: 0.8rem;
	}
	.scroll {
		max-height: 32rem;
		overflow: auto;
	}
	table {
		width: 100%;
		border-collapse: collapse;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
		font-size: 0.78rem;
		line-height: 1.45;
	}
	td {
		padding: 0 0.5rem;
		vertical-align: top;
	}
	.no {
		width: 1%;
		min-width: 2.5rem;
		text-align: right;
		color: var(--muted);
		user-select: none;
	}
	.code {
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}
	.sign {
		display: inline-block;
		width: 1ch;
		margin-right: 0.5ch;
		user-select: none;
		color: var(--muted);
	}
	tr.add {
		background: color-mix(in srgb, var(--ok-bg) 55%, transparent);
	}
	tr.del {
		background: color-mix(in srgb, var(--err-bg) 55%, transparent);
	}
	tr.add .sign {
		color: var(--ok);
	}
	tr.del .sign {
		color: var(--err);
	}
	tr.hunk,
	tr.note {
		color: var(--muted);
	}
	.hunk-text {
		padding: 0.15rem 0.5rem;
		background: color-mix(in srgb, var(--info-bg) 45%, transparent);
	}
</style>
