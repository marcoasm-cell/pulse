// A small, safe Markdown renderer for the agent's chat replies.
// Everything is HTML-escaped first, so the output only holds the tags made here.
// Covers what the agents write: fenced code, headings, lists, quotes, rules,
// tables, and inline code, bold, italic, strikethrough and links.

function escape(text: string): string {
	return text
		.replace(/&/g, '&amp;')
		.replace(/</g, '&lt;')
		.replace(/>/g, '&gt;')
		.replace(/"/g, '&quot;')
		.replace(/'/g, '&#39;');
}

// Back to the source text, for blocks rendered recursively (markdown() escapes again).
function unescape(text: string): string {
	return text.replace(/&(amp|lt|gt|quot|#39);/g, (m) =>
		({ '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" })[m] ?? m
	);
}

// Inline markup on already-escaped text.
function inline(text: string): string {
	// Code spans and URLs are set aside first, so nothing inside them is formatted.
	const kept: string[] = [];
	const keep = (html: string) => `\u0000${kept.push(html) - 1}\u0000`;
	const link = (href: string, label: string) =>
		keep(`<a href="${href}" target="_blank" rel="noopener noreferrer">${label}</a>`);
	const out = text
		.replace(/`([^`\n]+)`/g, (_, code: string) => keep(`<code>${code}</code>`))
		.replace(/\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)/g, (_, label: string, href: string) => link(href, label))
		.replace(/(^|[\s(])(https?:\/\/[^\s<)]+[^\s<).,;:!?'"])/g, (_, pre: string, href: string) => pre + link(href, href))
		.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
		.replace(/__([^_\n]+)__/g, '<strong>$1</strong>')
		.replace(/(^|[^*\w])\*([^*\s][^*\n]*?)\*(?!\*)/g, '$1<em>$2</em>')
		.replace(/(^|[^_\w])_([^_\s][^_\n]*?)_(?!\w)/g, '$1<em>$2</em>')
		.replace(/~~([^~\n]+)~~/g, '<del>$1</del>');
	return out.replace(/\u0000(\d+)\u0000/g, (_, i: string) => kept[Number(i)]);
}

const cells = (row: string) =>
	row
		.trim()
		.replace(/^\||\|$/g, '')
		.split('|')
		.map((c) => inline(c.trim()));

export function markdown(source: string): string {
	const lines = escape(source.replace(/\r\n?/g, '\n')).split('\n');
	const html: string[] = [];
	let i = 0;

	const isBlockStart = (l: string) =>
		/^\s*(```|~~~|#{1,6}\s|&gt;|[-*+]\s|\d+[.)]\s|(-{3,}|\*{3,}|_{3,})\s*$)/.test(l);

	while (i < lines.length) {
		const line = lines[i];

		// Fenced code block; the language is kept as a label.
		const fence = line.match(/^\s*(```|~~~)\s*([\w+#.-]*)/);
		if (fence) {
			const body: string[] = [];
			i++;
			while (i < lines.length && !lines[i].trim().startsWith(fence[1])) body.push(lines[i++]);
			i++;
			// The page copies the code when the button is clicked (see the chat page).
			html.push(
				`<div class="code-block"><div class="code-head"><span>${fence[2] || 'code'}</span>` +
					`<button type="button" class="copy-code">Copy</button></div>` +
					`<pre><code>${body.join('\n')}</code></pre></div>`
			);
			continue;
		}

		if (!line.trim()) {
			i++;
			continue;
		}

		const heading = line.match(/^(#{1,6})\s+(.*?)\s*#*\s*$/);
		if (heading) {
			const level = Math.min(heading[1].length + 2, 6);
			html.push(`<h${level}>${inline(heading[2])}</h${level}>`);
			i++;
			continue;
		}

		if (/^\s*(-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
			html.push('<hr>');
			i++;
			continue;
		}

		// Quotes are rendered recursively.
		if (/^\s*&gt;/.test(line)) {
			const body: string[] = [];
			while (i < lines.length && /^\s*&gt;/.test(lines[i])) body.push(lines[i++].replace(/^\s*&gt;\s?/, ''));
			html.push(`<blockquote>${markdown(unescape(body.join('\n')))}</blockquote>`);
			continue;
		}

		// Table: a header row, then a |---|---| row.
		if (line.includes('|') && i + 1 < lines.length && /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)+\|?\s*$/.test(lines[i + 1])) {
			const head = cells(line);
			i += 2;
			const rows: string[][] = [];
			while (i < lines.length && lines[i].includes('|') && lines[i].trim()) rows.push(cells(lines[i++]));
			html.push(
				`<div class="table"><table><thead><tr>${head.map((c) => `<th>${c}</th>`).join('')}</tr></thead><tbody>${rows
					.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`)
					.join('')}</tbody></table></div>`
			);
			continue;
		}

		// Lists, with one level of nesting by indentation.
		const item = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/);
		if (item) {
			const ordered = /\d/.test(item[2]);
			const tag = ordered ? 'ol' : 'ul';
			const start = ordered ? parseInt(item[2]) : 1;
			const items: string[] = [];
			while (i < lines.length) {
				const m = lines[i].match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/);
				if (m && m[1].length <= item[1].length) {
					items.push(inline(m[3].replace(/^\[ \]\s/, '☐ ').replace(/^\[x\]\s/i, '☑ ')));
					i++;
				} else if (lines[i].trim() && /^\s+/.test(lines[i])) {
					// Indented: a nested item or a continuation of the last one.
					const nested: string[] = [];
					while (i < lines.length && lines[i].trim() && lines[i].match(/^\s*/)![0].length > item[1].length) {
						nested.push(lines[i++].replace(/^\s{2,4}/, ''));
					}
					items[items.length - 1] += markdown(unescape(nested.join('\n')));
				} else break;
			}
			html.push(
				`<${tag}${ordered && start !== 1 ? ` start="${start}"` : ''}>${items.map((x) => `<li>${x}</li>`).join('')}</${tag}>`
			);
			continue;
		}

		// Paragraph: consecutive lines until a blank line or another block.
		const para: string[] = [];
		while (i < lines.length && lines[i].trim() && (para.length === 0 || !isBlockStart(lines[i]))) {
			para.push(lines[i++]);
		}
		html.push(`<p>${para.map(inline).join('<br>')}</p>`);
	}

	return html.join('');
}
