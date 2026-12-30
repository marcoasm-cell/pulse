// Unsent text (chat messages, run prompts) kept in the browser, so reloading
// the page or closing a panel doesn't lose it. Images aren't kept: too big.

const PREFIX = 'pulse:draft:';

export function loadDraft(key: string): string {
  try {
    return localStorage.getItem(PREFIX + key) ?? '';
  } catch {
    return '';
  }
}

// Empty text removes the draft.
export function saveDraft(key: string, text: string) {
  try {
    if (text.trim()) localStorage.setItem(PREFIX + key, text);
    else localStorage.removeItem(PREFIX + key);
  } catch {
    // Storage full or disabled: the draft just isn't kept.
  }
}
