/**
 * What helps to write a message to a session, none of it going to the hub: the prompts sent from
 * this device (kept per session, recalled with the arrow keys or a menu), a quote taken from the
 * transcript, and dictation through the browser's speech recognition. Nothing here sends a message.
 */

import { localValue } from '../../../shared/localValue';
import type { Language } from '../../../shared/i18n';

/** Prompts kept per session, and sessions kept: the oldest go first. */
export const HISTORY_PER_SESSION = 20;
const HISTORY_SESSIONS = 30;
/** A longer prompt is not kept (it is a pasted file, not a prompt to recall). */
export const HISTORY_ENTRY_MAX = 4000;
/** What a quote takes of a selection. */
export const QUOTE_MAX = 2000;

type History = Record<string, string[]>;

function readHistory(raw: unknown): History | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null;
  const out: History = {};
  for (const [id, list] of Object.entries(raw)) {
    if (Array.isArray(list)) out[id] = list.filter((item): item is string => typeof item === 'string').slice(0, HISTORY_PER_SESSION);
  }
  return out;
}

/** Newest first, per session id, on this device only. */
export const promptHistory = localValue<History>('lineup.sessions.promptHistory.v1', {}, readHistory);

/** The list with one more prompt on top: no duplicate, blank or oversize prompt, capped. */
export function remembered(list: readonly string[], prompt: string): string[] {
  const text = prompt.trim();
  if (!text || text.length > HISTORY_ENTRY_MAX) return [...list];
  return [text, ...list.filter((item) => item !== text)].slice(0, HISTORY_PER_SESSION);
}

export function rememberPrompt(sessionId: string, prompt: string): void {
  promptHistory.set((all) => {
    const list = remembered(all[sessionId] ?? [], prompt);
    if (list.length === 0) return all;
    // The session just written goes last, so the least recently written ones are dropped first.
    const others = Object.entries(all).filter(([id]) => id !== sessionId);
    return Object.fromEntries([...others.slice(-(HISTORY_SESSIONS - 1)), [sessionId, list]]);
  });
}

/** Where the arrow keys are in the history: `index` 0 is the newest, `draft` what was typed before. */
export interface Recall {
  index: number;
  draft: string;
}

export interface Recalled {
  text: string;
  recall: Recall | null;
}

/**
 * Up recalls an older prompt, only from the very start of the box (so a long message stays
 * editable with the arrows); Down comes back toward the draft, from either edge of a recalled prompt. Null: the
 * key keeps its usual job.
 */
export function stepRecall(
  history: readonly string[],
  recall: Recall | null,
  key: 'ArrowUp' | 'ArrowDown',
  text: string,
  caret: { start: number; end: number },
): Recalled | null {
  if (caret.start !== caret.end) return null;
  if (key === 'ArrowUp') {
    if (caret.start !== 0 || history.length === 0) return null;
    const index = recall ? Math.min(recall.index + 1, history.length - 1) : 0;
    return { text: history[index]!, recall: { index, draft: recall ? recall.draft : text } };
  }
  // After an Up the caret sits at the start, so a recalled prompt is left from either edge.
  if (!recall || (caret.end !== text.length && caret.end !== 0)) return null;
  if (recall.index === 0) return { text: recall.draft, recall: null };
  return { text: history[recall.index - 1]!, recall: { index: recall.index - 1, draft: recall.draft } };
}

/** A selection as a Markdown quote, cut at its limit; empty when nothing is selected. */
export function quoteOf(selected: string): string {
  const clean = selected.replace(/\r\n?/g, '\n').trim();
  if (!clean) return '';
  const cut = clean.length > QUOTE_MAX ? `${clean.slice(0, QUOTE_MAX).trimEnd()}…` : clean;
  return cut
    .split('\n')
    .map((line) => (line ? `> ${line}` : '>'))
    .join('\n');
}

/** The box with a quote added after what is there, and a blank line for the answer. */
export function withQuote(text: string, selected: string): string {
  const quote = quoteOf(selected);
  if (!quote) return text;
  const before = text.trimEnd();
  return `${before ? `${before}\n\n` : ''}${quote}\n\n`;
}

/** What was said added to the box, with one space between, never a double one. */
export function withSpoken(text: string, spoken: string): string {
  const said = spoken.trim();
  if (!said) return text;
  if (!text || /\s$/.test(text)) return `${text}${said}`;
  return `${text} ${said}`;
}

const SPEECH_LANGUAGE: Record<Language, string> = { fr: 'fr-FR', en: 'en-US', es: 'es-ES', zh: 'zh-CN' };

export const speechLanguage = (language: Language): string => SPEECH_LANGUAGE[language];

/** The part of the Web Speech API the composer uses. */
export interface Recognizer {
  lang: string;
  continuous: boolean;
  interimResults: boolean;
  onresult: ((event: { resultIndex: number; results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }> }) => void) | null;
  onerror: ((event: { error: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
  abort: () => void;
}

type RecognizerClass = new () => Recognizer;

/** The browser's speech recognition, or null where it has none (Firefox, most embedded views). */
export function recognizerClass(): RecognizerClass | null {
  if (typeof window === 'undefined') return null;
  const scope = window as unknown as { SpeechRecognition?: RecognizerClass; webkitSpeechRecognition?: RecognizerClass };
  return scope.SpeechRecognition ?? scope.webkitSpeechRecognition ?? null;
}
