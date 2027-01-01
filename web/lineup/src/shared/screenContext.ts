/**
 * What the screen in front of the user is about, for a message written from the chat opened
 * over it (hub-api.md §20.10). A screen declares the item it shows and the state that
 * matters with `useScreenContext`; one that declares nothing is known by its name alone.
 * Only references leave: a type, an id, a title, a filter. Never the page's text, and from
 * a screen of `NAME_ONLY` (settings, keys, payments) nothing but the name.
 */

import { useEffect, useSyncExternalStore } from 'react';

export interface ScreenItem {
  type: string;
  id: string;
  title?: string | null;
}

/** What a screen declares; a value that is missing or not one word is left out. */
export interface Declared {
  item?: ScreenItem | null;
  state?: Record<string, string | string[] | null | undefined>;
}

/** The `context` of a message, as the hub reads it. */
export interface ScreenContext {
  screen: string;
  item?: { type: string; id: string; title?: string };
  state?: Record<string, string | string[]>;
}

export const NAME_ONLY: ReadonlySet<string> = new Set([
  'settings',
  'accounts',
  'models',
  'passkeys',
  'pairing',
  'payments',
  'security',
  'devices',
  'tools',
]);

const NAME = /^[a-z][a-z0-9_]{0,39}$/;
const WORD = /^[A-Za-z0-9_.:@/+=~#-]+$/;
const MAX_ID = 200;
const MAX_TITLE = 200;
const MAX_STATE = 8;
const MAX_VALUE = 64;
const MAX_SELECTION = 20;

let declared: Declared | null = null;
const listeners = new Set<() => void>();
const changed = () => listeners.forEach((listener) => listener());
const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => void listeners.delete(listener);
};

/** Declares what this screen shows, for as long as it is mounted. */
export function useScreenContext(context: Declared | null): void {
  const key = JSON.stringify(context);
  useEffect(() => {
    const mine = JSON.parse(key) as Declared | null;
    declared = mine;
    changed();
    return () => {
      if (declared !== mine) return;
      declared = null;
      changed();
    };
  }, [key]);
}

export function useDeclaredContext(): Declared | null {
  return useSyncExternalStore(subscribe, () => declared);
}

/** A place's id as a screen's name: `proReminders` and `persoReminders` are `reminders`. */
export function screenName(id: string): string {
  const name = id
    .replace(/^(pro|perso)(?=[A-Z])/, '')
    .replace(/[A-Z]/g, (letter) => `_${letter.toLowerCase()}`)
    .replace(/[^a-z0-9_]/g, '')
    .replace(/^[_0-9]+/, '')
    .slice(0, 40);
  return NAME.test(name) ? name : 'app';
}

const word = (value: unknown, limit: number): value is string => typeof value === 'string' && value.length <= limit && WORD.test(value);

export function contextOf(screen: string, shown: Declared | null): ScreenContext {
  const context: ScreenContext = { screen };
  if (!shown || NAME_ONLY.has(screen)) return context;
  const item = shown.item;
  if (item && NAME.test(item.type) && word(item.id, MAX_ID)) {
    const title = (item.title ?? '').replace(/\s+/g, ' ').trim().slice(0, MAX_TITLE);
    context.item = { type: item.type, id: item.id, ...(title ? { title } : {}) };
  }
  const state: Record<string, string | string[]> = {};
  for (const [key, value] of Object.entries(shown.state ?? {})) {
    if (Object.keys(state).length >= MAX_STATE || !NAME.test(key)) continue;
    if (Array.isArray(value)) {
      const words = value.filter((one) => word(one, MAX_VALUE)).slice(0, MAX_SELECTION);
      if (words.length) state[key] = words;
    } else if (word(value, MAX_VALUE)) {
      state[key] = value;
    }
  }
  if (Object.keys(state).length) context.state = state;
  return context;
}

/** What the composer's chip says is attached: the screen, then the item's title. */
export interface AttachedScreen {
  context: ScreenContext;
  label: string;
}

export function attachedScreen(screen: string, title: string, shown: Declared | null): AttachedScreen {
  const context = contextOf(screen, shown);
  return { context, label: [title, context.item?.title].filter(Boolean).join(' · ') };
}
