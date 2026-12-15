/**
 * The session shortcuts: the same map the native help sheet shows (`SessionShortcut` in HubCore).
 * `mod` is Ctrl, or ⌘ on Apple keyboards. Keys are matched by `event.code`, so an Option or
 * AltGr layout never turns a chord into another character.
 */

export type ShortcutId = 'palette' | 'help' | 'next' | 'previous' | 'composer' | 'sendNow' | 'approve' | 'deny' | 'changes';

export interface ShortcutKey {
  code: string;
  mod: boolean;
  alt: boolean;
  shift: boolean;
}

export interface Shortcut extends ShortcutKey {
  id: ShortcutId;
  group: 'general' | 'sessions' | 'prompt';
}

export const SHORTCUTS: readonly Shortcut[] = [
  { id: 'palette', group: 'general', code: 'KeyK', mod: true, alt: false, shift: false },
  { id: 'help', group: 'general', code: 'Slash', mod: true, alt: false, shift: false },
  { id: 'next', group: 'sessions', code: 'ArrowDown', mod: true, alt: true, shift: false },
  { id: 'previous', group: 'sessions', code: 'ArrowUp', mod: true, alt: true, shift: false },
  { id: 'composer', group: 'sessions', code: 'KeyP', mod: true, alt: true, shift: false },
  { id: 'sendNow', group: 'sessions', code: 'Enter', mod: true, alt: false, shift: true },
  { id: 'changes', group: 'sessions', code: 'KeyE', mod: true, alt: true, shift: false },
  { id: 'approve', group: 'prompt', code: 'KeyY', mod: true, alt: true, shift: false },
  { id: 'deny', group: 'prompt', code: 'KeyN', mod: true, alt: true, shift: false },
];

/** Keys the app and the browsers already use; no shortcut above may take one. */
export const RESERVED: readonly ShortcutKey[] = [
  { code: 'KeyR', mod: true, alt: false, shift: false },
  { code: 'KeyF', mod: true, alt: false, shift: false },
  { code: 'KeyG', mod: true, alt: false, shift: false },
  { code: 'Enter', mod: true, alt: false, shift: false },
  { code: 'Digit1', mod: true, alt: false, shift: false },
  { code: 'Digit2', mod: true, alt: false, shift: false },
  { code: 'Digit3', mod: true, alt: false, shift: false },
  { code: 'KeyS', mod: true, alt: false, shift: false },
];

export function sameKey(a: ShortcutKey, b: ShortcutKey): boolean {
  return a.code === b.code && a.mod === b.mod && a.alt === b.alt && a.shift === b.shift;
}

type KeyEventLike = Pick<KeyboardEvent, 'code' | 'metaKey' | 'ctrlKey' | 'altKey' | 'shiftKey'> &
  Partial<Pick<KeyboardEvent, 'key' | 'repeat' | 'getModifierState'>>;

/** Shortcuts that answer or send: never on a held key. */
export const GUARDED: readonly ShortcutId[] = ['approve', 'deny', 'sendNow'];

/** AltGr (and Ctrl+Alt on layouts that type with it) produces a character: that is typing, not a chord. */
function typesACharacter(event: KeyEventLike): boolean {
  if (event.getModifierState?.('AltGraph')) return true;
  const key = event.key;
  if (!event.ctrlKey || !event.altKey || event.metaKey || !key || key.length !== 1) return false;
  const base = event.code.startsWith('Key') ? event.code.slice(3).toLowerCase() : null;
  return base !== null && key.toLowerCase() !== base;
}

export function matchShortcut(event: KeyEventLike): Shortcut | null {
  if (typesACharacter(event)) return null;
  const pressed: ShortcutKey = {
    code: event.code,
    mod: event.metaKey || event.ctrlKey,
    alt: event.altKey,
    shift: event.shiftKey,
  };
  return SHORTCUTS.find((shortcut) => sameKey(shortcut, pressed)) ?? null;
}

const GLYPHS: Record<string, string> = { ArrowDown: '↓', ArrowUp: '↑', Enter: '↩', Slash: '/' };

export function keyLabel(shortcut: ShortcutKey, apple: boolean): string {
  const key = GLYPHS[shortcut.code] ?? shortcut.code.replace(/^Key/, '');
  if (apple) return `${shortcut.alt ? '⌥' : ''}${shortcut.shift ? '⇧' : ''}${shortcut.mod ? '⌘' : ''}${key}`;
  return [shortcut.mod ? 'Ctrl' : '', shortcut.alt ? 'Alt' : '', shortcut.shift ? 'Shift' : '', key].filter(Boolean).join(' ');
}

export function isAppleKeyboard(platform: string = typeof navigator === 'undefined' ? '' : navigator.platform): boolean {
  return /Mac|iPhone|iPad|iPod/.test(platform);
}

/** The session after (`+1`) or before (`-1`) the open one; the first, or the last, when none is open. */
export function stepSession(ids: readonly string[], current: string | null, direction: 1 | -1): string | null {
  if (ids.length === 0) return null;
  const index = current === null ? -1 : ids.indexOf(current);
  if (index === -1) return direction === 1 ? ids[0]! : ids[ids.length - 1]!;
  return ids[Math.min(Math.max(index + direction, 0), ids.length - 1)]!;
}

const SESSION_ROW = 'a[data-session-row]';

function press(selector: string): boolean {
  const target = document.querySelector<HTMLElement>(selector);
  if (!target || (target as HTMLButtonElement).disabled) return false;
  target.click();
  return true;
}

/** How long a prompt card must have been shown before a key may answer it. */
export const PROMPT_GRACE_MS = 700;

function editing(): boolean {
  const active = document.activeElement;
  if (!(active instanceof HTMLElement)) return false;
  return active.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(active.tagName);
}

function inViewport(element: HTMLElement): boolean {
  const box = element.getBoundingClientRect();
  return box.bottom > 0 && box.top < window.innerHeight && box.right > 0 && box.left < window.innerWidth;
}

/**
 * Answers the prompt card in view, never by accident: not from a text field, not on a card shown
 * a moment ago or scrolled out of sight, and a risky or deny-first card only has its Allow button
 * focused, so the answer stays a deliberate press. A question has no shortcut button at all.
 */
export function answerPrompt(id: 'approve' | 'deny', now: number): boolean {
  if (editing()) return false;
  const button = document.querySelector<HTMLButtonElement>(`[data-shortcut="${id}"]`);
  const card = button?.closest<HTMLElement>('[data-shown-at]');
  if (!button || !card || button.disabled) return false;
  if (now - Number(card.dataset.shownAt) < PROMPT_GRACE_MS || !inViewport(card)) return false;
  if (id === 'approve' && card.dataset.confirm === 'true') {
    button.focus();
    return true;
  }
  button.click();
  return true;
}

/** Runs a session shortcut on the screen in view; false when there is nothing to act on. */
export function runSessionShortcut(id: ShortcutId): boolean {
  switch (id) {
    case 'next':
    case 'previous': {
      const rows = Array.from(document.querySelectorAll<HTMLAnchorElement>(SESSION_ROW));
      const open = rows.findIndex((row) => row.getAttribute('aria-current') === 'true');
      const ids = rows.map((_, index) => String(index));
      const next = stepSession(ids, open === -1 ? null : String(open), id === 'next' ? 1 : -1);
      if (next === null) return false;
      rows[Number(next)]?.click();
      return true;
    }
    case 'composer': {
      const field = document.querySelector<HTMLTextAreaElement>('[data-shortcut="composer"]');
      if (!field || field.disabled) return false;
      field.focus();
      return true;
    }
    case 'sendNow':
      return press('[data-shortcut="send-now"]');
    case 'approve':
    case 'deny':
      return answerPrompt(id, Date.now());
    case 'changes':
      return press('[data-shortcut="changes"]');
    default:
      return false;
  }
}

export const SHORTCUTS_HELP_EVENT = 'lineup:shortcuts-help';
