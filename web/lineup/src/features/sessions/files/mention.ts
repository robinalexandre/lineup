/**
 * "Mention in message": a file's path waits here, in memory only, for the session's message
 * box, which takes it the next time it is shown (docs/hub-api.md §8.21). Nothing is sent.
 */

const waiting = new Map<string, string[]>();
const listeners = new Set<() => void>();

export function mentionPath(sessionId: string, path: string): void {
  const list = waiting.get(sessionId) ?? [];
  if (!list.includes(path)) list.push(path);
  waiting.set(sessionId, list);
  for (const listener of [...listeners]) listener();
}

/** The paths waiting for this session's message box, handed over once. */
export function takeMentions(sessionId: string): string[] {
  const list = waiting.get(sessionId) ?? [];
  waiting.delete(sessionId);
  return list;
}

export function onMention(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

/** The message with each path appended as inline code, separated from the words before it. */
export function withMentions(text: string, paths: readonly string[]): string {
  if (paths.length === 0) return text;
  const mentions = paths.map((path) => `\`${path.replace(/`/g, "'")}\``).join(' ');
  const gap = text.length === 0 || /\s$/.test(text) ? '' : ' ';
  return `${text}${gap}${mentions} `;
}
