<!-- Browses a project's repository, read-only: ?path= a directory, ?file= a file, ?ref= a commit. -->
<script lang="ts">
	import { untrack } from 'svelte';
	import { SvelteMap, SvelteSet } from 'svelte/reactivity';
	import { page } from '$app/state';
	import { api, type Project, type RepoEntry, type RepoFile, type RepoTree } from '#lib/api.ts';
	import { message } from '#lib/format.ts';
	import Icon from '#lib/Icon.svelte';

	const id = $derived(Number(page.params.id));
	const params = $derived(page.url.searchParams);
	const filePath = $derived(params.get('file'));
	const dirPath = $derived(filePath ? parentOf(filePath) : (params.get('path') ?? ''));
	const ref = $derived(params.get('ref') ?? undefined);

	let project = $state<Project | null>(null);
	let tree = $state<RepoTree | null>(null);
	let file = $state<RepoFile | null>(null);
	let error = $state('');

	$effect(() => {
		api.project(id).then(
			(p) => (project = p),
			(err) => (error = message(err))
		);
	});

	// A slow answer for a page already left is dropped.
	let loading = 0;
	$effect(() => {
		const n = ++loading;
		const [projectId, path, dir, at] = [id, filePath, dirPath, ref];
		tree = null;
		file = null;
		error = '';
		const done = (fn: () => void) => n === loading && fn();
		const load = path
			? api.projectFile(projectId, path, at).then((f) => done(() => (file = f)))
			: api.projectTree(projectId, dir, at).then((t) => done(() => (tree = t)));
		load.catch((err) => done(() => (error = message(err))));
	});

	// The explorer, always beside the content like VS Code's: each directory
	// is read once, when first opened; the current one's ancestors are opened.
	const dirs = new SvelteMap<string, { entries?: RepoEntry[]; error?: string }>();
	const open = new SvelteSet<string>();
	let treeKey = '';
	$effect(() => {
		const key = `${id}@${ref ?? ''}`;
		const dir = dirPath;
		untrack(() => {
			if (key !== treeKey) {
				treeKey = key;
				dirs.clear();
				open.clear();
			}
			const parts = dir.split('/').filter(Boolean);
			for (let i = 0; i <= parts.length; i++) expand(parts.slice(0, i).join('/'));
		});
	});

	function expand(path: string) {
		open.add(path);
		if (dirs.has(path)) return;
		dirs.set(path, {});
		const key = treeKey;
		api.projectTree(id, path, ref).then(
			(t) => key === treeKey && dirs.set(path, { entries: t.entries }),
			(err) => key === treeKey && dirs.set(path, { error: message(err) })
		);
	}

	function toggle(path: string) {
		if (open.has(path)) open.delete(path);
		else expand(path);
	}

	const sha = $derived(file?.sha ?? tree?.sha ?? null);
	const crumbs = $derived.by(() => {
		const parts = (filePath ?? dirPath).split('/').filter(Boolean);
		return parts.map((name, i) => ({ name, path: parts.slice(0, i + 1).join('/'), last: i === parts.length - 1 }));
	});
	const lines = $derived(file?.content == null ? [] : file.content.replace(/\n$/, '').split('\n'));

	function parentOf(path: string) {
		return path.includes('/') ? path.slice(0, path.lastIndexOf('/')) : '';
	}

	// At the same commit, unless `latest`.
	function href(query: { path?: string; file?: string }, latest = false) {
		const q = new URLSearchParams();
		if (query.file) q.set('file', query.file);
		else if (query.path) q.set('path', query.path);
		if (ref && !latest) q.set('ref', ref);
		const s = q.toString();
		return `/projects/${id}/files${s ? `?${s}` : ''}`;
	}

	function size(bytes: number | null) {
		if (bytes == null) return '';
		if (bytes < 1024) return `${bytes} B`;
		if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
		return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
	}
</script>

<div class="page-head">
	<div>
		<a href="/projects/{id}">← {project?.name ?? 'Project'}</a>
		<h1>Files</h1>
		<p class="muted">
			{#if ref}
				At commit <code>{(sha ?? ref).slice(0, 7)}</code> ·
				<a href={href({ file: filePath ?? undefined, path: dirPath }, true)}>see latest</a>
			{:else}
				{project?.branch ?? 'dev'} as last fetched{#if sha}&nbsp;· <code>{sha.slice(0, 7)}</code>{/if}
			{/if}
		</p>
	</div>
</div>

{#snippet branch(path: string, depth: number)}
	{@const node = dirs.get(path)}
	{#if node?.error}
		<p class="tree-note error" style:--depth={depth}>{node.error}</p>
	{:else if !node?.entries}
		<p class="tree-note muted" style:--depth={depth}>Loading…</p>
	{:else if !node.entries.length}
		<p class="tree-note muted" style:--depth={depth}>Empty</p>
	{:else}
		<ul style:--depth={depth}>
			{#each node.entries as e (e.path)}
				{@const expanded = open.has(e.path)}
				<li>
					{#if e.type === 'dir'}
						<button
							type="button"
							class="row"
							aria-expanded={expanded}
							class:current={!filePath && e.path === dirPath}
							style:--depth={depth}
							title={e.path}
							onclick={() => toggle(e.path)}
						>
							<span class="chev" class:open={expanded}><Icon name="chevron" size={14} /></span>
							<span class="icon dir"><Icon name="projects" size={15} /></span>
							<span class="label">{e.name}</span>
						</button>
						{#if expanded}{@render branch(e.path, depth + 1)}{/if}
					{:else if e.type === 'submodule'}
						<div class="row muted" style:--depth={depth} title="Git submodule: not part of this repository">
							<span class="chev"></span>
							<span class="icon"><Icon name="link" size={15} /></span>
							<span class="label">{e.name}</span>
						</div>
					{:else}
						<a
							class="row"
							class:current={e.path === filePath}
							aria-current={e.path === filePath ? 'page' : undefined}
							style:--depth={depth}
							title={e.path}
							href={href({ file: e.path })}
							{@attach (el) => {
								if (e.path === filePath) el.scrollIntoView({ block: 'nearest' });
							}}
						>
							<span class="chev"></span>
							<span class="icon"><Icon name={e.type === 'symlink' ? 'link' : 'file'} size={15} /></span>
							<span class="label">{e.name}</span>
						</a>
					{/if}
				</li>
			{/each}
		</ul>
	{/if}
{/snippet}

<div class="browser">
	<aside class="card explorer" aria-label="Explorer">
		<a class="explorer-head" href={href({})} title="Open the repository root">{project?.repo_name ?? 'Files'}</a>
		{@render branch('', 0)}
	</aside>

	<div class="content">
		<nav class="crumbs" aria-label="Path">
			<a href={href({})}>{project?.repo_name ?? 'root'}</a>
			{#each crumbs as c (c.path)}
				<span class="muted">/</span>
				{#if c.last}
					<strong>{c.name}</strong>
				{:else}
					<a href={href({ path: c.path })}>{c.name}</a>
				{/if}
			{/each}
		</nav>

		{#if error}
			<p class="error">{error}</p>
		{:else if file}
			<section class="card viewer">
				<header>
					<span class="path">{file.path}</span>
					<span class="muted">{size(file.size)}</span>
				</header>
				{#if file.type === 'symlink'}
					<p class="note"><Icon name="link" size={14} /> Symbolic link to <code>{file.content}</code></p>
				{:else if file.binary}
					<p class="muted note">Binary file, not shown.</p>
				{:else if file.too_large}
					<p class="muted note">Too large to show ({size(file.size)}).</p>
				{:else if !lines.length || (lines.length === 1 && lines[0] === '')}
					<p class="muted note">Empty file.</p>
				{:else}
					<div class="scroll">
						<table class="code">
							<tbody>
								{#each lines as line, i (i)}
									<tr>
										<td class="no">{i + 1}</td>
										<td class="text">{line}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</div>
				{/if}
			</section>
		{:else if tree}
			<section class="card listing">
				{#if dirPath}
					<a class="entry" href={href({ path: parentOf(dirPath) })}><span class="icon"></span><span>..</span></a>
				{/if}
				{#each tree.entries as e (e.path)}
					{#if e.type === 'dir'}
						<a class="entry" href={href({ path: e.path })}>
							<span class="icon dir"><Icon name="projects" size={16} /></span><span class="name">{e.name}</span>
						</a>
					{:else if e.type === 'submodule'}
						<div class="entry muted" title="Git submodule: not part of this repository">
							<span class="icon"><Icon name="link" size={16} /></span><span class="name">{e.name}</span><span>submodule</span>
						</div>
					{:else}
						<a class="entry" href={href({ file: e.path })}>
							<span class="icon"><Icon name={e.type === 'symlink' ? 'link' : 'file'} size={16} /></span>
							<span class="name">{e.name}</span>
							<span class="muted">{size(e.size)}</span>
						</a>
					{/if}
				{:else}
					<p class="muted note">Empty directory.</p>
				{/each}
			</section>
		{:else}
			<p class="muted">Loading…</p>
		{/if}
	</div>
</div>

<style>
	.browser {
		display: grid;
		grid-template-columns: minmax(200px, 280px) minmax(0, 1fr);
		gap: 1rem;
		align-items: start;
	}
	.content {
		min-width: 0;
	}
	.explorer {
		position: sticky;
		top: 1rem;
		max-height: calc(100vh - 2rem);
		overflow: auto;
		padding: 0 0 0.4rem;
		font-size: 0.85rem;
	}
	.explorer-head {
		position: sticky;
		top: 0;
		z-index: 1;
		display: block;
		padding: 0.5rem 0.75rem;
		border-bottom: 1px solid var(--border);
		background: var(--muted-bg);
		color: inherit;
		font-size: 0.75rem;
		font-weight: 700;
		letter-spacing: 0.04em;
		text-transform: uppercase;
		text-decoration: none;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.explorer ul {
		position: relative;
		margin: 0;
		padding: 0;
		list-style: none;
	}
	/* Indent guides, as in VS Code. */
	.explorer ul ul::before {
		content: '';
		position: absolute;
		top: 0;
		bottom: 0;
		left: calc(0.5rem + (var(--depth) - 1) * 12px + 7px);
		border-left: 1px solid var(--border);
		pointer-events: none;
	}
	.row {
		display: flex;
		align-items: center;
		gap: 0.3rem;
		width: 100%;
		margin: 0;
		padding: 0.15rem 0.5rem 0.15rem calc(0.5rem + var(--depth) * 12px);
		border: 0;
		border-radius: 0;
		background: none;
		color: inherit;
		font: inherit;
		text-align: left;
		text-decoration: none;
		cursor: pointer;
	}
	div.row {
		cursor: default;
	}
	.row:hover {
		background: var(--muted-bg);
	}
	.row.current {
		background: var(--muted-bg);
		box-shadow: inset 2px 0 0 var(--accent);
		font-weight: 600;
	}
	.chev {
		display: inline-flex;
		flex: none;
		width: 14px;
		color: var(--muted);
		transition: transform 0.1s;
	}
	.chev.open {
		transform: rotate(90deg);
	}
	.label {
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.tree-note {
		margin: 0;
		padding: 0.15rem 0.5rem 0.15rem calc(0.5rem + var(--depth) * 12px + 14px + 0.3rem);
		font-size: 0.8rem;
	}
	@media (max-width: 760px) {
		.browser {
			grid-template-columns: minmax(0, 1fr);
		}
		.explorer {
			position: static;
			max-height: 40vh;
		}
	}
	code {
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
	}
	.crumbs {
		display: flex;
		flex-wrap: wrap;
		align-items: baseline;
		gap: 0.35rem;
		margin-bottom: 1rem;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
		font-size: 0.9rem;
		overflow-wrap: anywhere;
	}
	.listing,
	.viewer {
		padding: 0;
		overflow: hidden;
	}
	.entry {
		display: flex;
		align-items: center;
		gap: 0.6rem;
		padding: 0.45rem 0.9rem;
		color: inherit;
		text-decoration: none;
		font-size: 0.9rem;
	}
	.entry:not(:first-child) {
		border-top: 1px solid var(--border);
	}
	a.entry:hover {
		background: var(--muted-bg);
	}
	.icon {
		display: inline-flex;
		width: 16px;
		color: var(--muted);
	}
	.icon.dir {
		color: var(--accent);
	}
	.name {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.entry > span:last-child:not(.name) {
		font-size: 0.8rem;
	}
	header {
		display: flex;
		align-items: baseline;
		gap: 0.75rem;
		padding: 0.5rem 0.9rem;
		border-bottom: 1px solid var(--border);
		background: var(--muted-bg);
		font-size: 0.85rem;
	}
	header .path {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
	}
	.note {
		display: flex;
		align-items: center;
		gap: 0.4rem;
		margin: 0;
		padding: 0.75rem 0.9rem;
		font-size: 0.85rem;
	}
	.scroll {
		max-height: 75vh;
		overflow: auto;
	}
	table.code {
		width: 100%;
		border-collapse: collapse;
		font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
		font-size: 0.8rem;
		line-height: 1.5;
	}
	.code td {
		padding: 0 0.75rem;
		vertical-align: top;
		border: 0;
	}
	.code .no {
		width: 1%;
		min-width: 3rem;
		text-align: right;
		color: var(--muted);
		user-select: none;
	}
	.code .text {
		white-space: pre-wrap;
		overflow-wrap: anywhere;
		tab-size: 4;
	}
	.code tr:hover {
		background: var(--muted-bg);
	}
</style>
