/**
 * The message a rewind gives back: it waits here, in memory only, for the session's message box,
 * which takes it the next time it is shown (docs/hub-api.md §8.25). Nothing is sent.
 */

const waiting = new Map<string, string>();
const listeners = new Set<() => void>();

export function putDraft(sessionId: string, text: string): void {
  waiting.set(sessionId, text);
  for (const listener of [...listeners]) listener();
}

/** The message waiting for this session's message box, handed over once. */
export function takeDraft(sessionId: string): string | null {
  const text = waiting.get(sessionId) ?? null;
  waiting.delete(sessionId);
  return text;
}

export function onDraft(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

/** What the box holds with the given message back in it: before what was already typed. */
export function withDraft(current: string, draft: string): string {
  return current.trim() ? `${draft}\n\n${current}` : draft;
}
