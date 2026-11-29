// Turns a file's unified diff (from `git show`) into rows to display.

export type DiffRowKind = 'hunk' | 'add' | 'del' | 'ctx' | 'note';

export interface DiffRow {
	kind: DiffRowKind;
	// Line numbers in the old and new file; null where the line isn't in it.
	old: number | null;
	new: number | null;
	text: string;
}

export function diffRows(patch: string): DiffRow[] {
	const rows: DiffRow[] = [];
	let oldNo = 0;
	let newNo = 0;
	let inHunk = false;
	const lines = patch.split('\n');
	// The patch ends with a newline: no row for the empty string after it.
	if (lines.at(-1) === '') lines.pop();
	for (const line of lines) {
		const hunk = line.match(/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)$/);
		if (hunk) {
			oldNo = Number(hunk[1]);
			newNo = Number(hunk[2]);
			inHunk = true;
			rows.push({ kind: 'hunk', old: null, new: null, text: line });
		} else if (!inHunk) {
			// File header (diff --git, index, ---/+++): shown elsewhere.
		} else if (line.startsWith('+')) {
			rows.push({ kind: 'add', old: null, new: newNo++, text: line.slice(1) });
		} else if (line.startsWith('-')) {
			rows.push({ kind: 'del', old: oldNo++, new: null, text: line.slice(1) });
		} else if (line.startsWith('\\')) {
			rows.push({ kind: 'note', old: null, new: null, text: line.slice(2) });
		} else {
			rows.push({ kind: 'ctx', old: oldNo++, new: newNo++, text: line.slice(1) });
		}
	}
	return rows;
}
