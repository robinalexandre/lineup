/** The key row of a terminal on a phone or a browser: sticky Ctrl and Alt, and the keys the user defines. */

import { localValue } from '../../../shared/localValue';

export interface CustomKey {
  label: string;
  keys: string;
}

export const MAX_CUSTOM_KEYS = 12;

export const KEY_ESC = '\x1b';
export const KEY_TAB = '\t';
export const ARROWS = { up: '\x1b[A', down: '\x1b[B', right: '\x1b[C', left: '\x1b[D' } as const;

export interface Modifiers {
  ctrl: boolean;
  alt: boolean;
}

/** What a typed character becomes with Ctrl and Alt held: Ctrl-C is \x03, Alt prefixes Escape. */
export function withModifiers(data: string, held: Modifiers): string {
  let out = data;
  if (held.ctrl && out.length === 1) {
    const code = out.toUpperCase().charCodeAt(0);
    if (code >= 0x40 && code <= 0x5f) out = String.fromCharCode(code - 0x40);
    else if (out === ' ') out = '\x00';
    else if (out === '?') out = '\x7f';
  }
  return held.alt ? `\x1b${out}` : out;
}

/** The characters a user wrote as `\n`, `\t`, `\e`, `\r`, `\\` and `\x03` in a custom key. */
export function parseKeys(text: string): string {
  return text.replace(/\\(x[0-9a-fA-F]{2}|[ntre\\])/g, (_, code: string) => {
    if (code.startsWith('x')) return String.fromCharCode(parseInt(code.slice(1), 16));
    return { n: '\n', t: '\t', r: '\r', e: '\x1b', '\\': '\\' }[code] ?? code;
  });
}

function readKeys(raw: unknown): CustomKey[] | null {
  if (!Array.isArray(raw)) return null;
  const keys = raw.flatMap((item): CustomKey[] => {
    const k = item as { label?: unknown; keys?: unknown };
    return typeof k?.label === 'string' && typeof k.keys === 'string' && k.label && k.keys ? [{ label: k.label, keys: k.keys }] : [];
  });
  return keys.slice(0, MAX_CUSTOM_KEYS);
}

/** The user's own keys, kept on this device only. */
export const customKeys = localValue<CustomKey[]>('lineup.sessions.terminalKeys', [], readKeys);

export const TEXT_SIZES = [10, 12, 14, 16, 18, 22] as const;
export const textSize = localValue<number>('lineup.sessions.terminalSize', 14, (raw) =>
  typeof raw === 'number' && TEXT_SIZES.includes(raw as (typeof TEXT_SIZES)[number]) ? raw : null,
);
