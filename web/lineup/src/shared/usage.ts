/**
 * The one usage tracker (docs/hub-api.md §35, docs/usage-analytics.md): which screens and
 * actions are used and which loads are slow, sent to the user's own hub and nowhere else.
 *
 * Names, counts and durations only. A name is a slug the hub's allow-list accepts
 * (`[a-z][a-z0-9_.]{0,39}`): one that does not fit is dropped, never sent. Nothing is sent
 * unless the server lists `usage_analytics` in `/about`; a `404` turns the tracker off until
 * the feature has been absent from `/about` and is listed again. Events wait in memory and go
 * in one batch: 3 s after the first, or at 20, or when the page is hidden. A failed post is
 * dropped, never retried. The web app has no push, so it sends no notification events.
 */

import { offers } from './assistant';

export const SLOW_MS = 1_500;
const FLUSH_AFTER_MS = 3_000;
const FLUSH_AT = 20;
const MAX_MS = 600_000;
const SLUG = /^[a-z][a-z0-9_.]{0,39}$/;

export type UsageEvent =
  | { kind: 'screen_opened' | 'action_used'; name: string; at: string; id: string }
  | { kind: 'slow_load'; name: string; at: string; id: string; ms: number };

/** Posts a batch; resolves with the HTTP status, `0` when it never got there. */
export type UsageSender = (events: UsageEvent[], options: { keepalive: boolean }) => Promise<number>;

let sender: UsageSender | null = null;
let queue: UsageEvent[] = [];
let timer: ReturnType<typeof setTimeout> | null = null;
let off = false;
let sawUnlisted = false;
let suspended = false;
let lastScreen: string | null = null;

/**
 * A name as the slug the hub takes ("mail-send" is "mail_send"), or null when it does not fit:
 * a phrase, a capital, an address or an id is dropped, never reshaped.
 */
export function slug(raw: string): string | null {
  const name = raw.replace(/-/g, '_');
  return SLUG.test(name) ? name : null;
}

function newId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`;
}

/** Whether events may be kept now: the server offers it, and it did not answer 404 since. */
function active(): boolean {
  if (suspended || sender === null) return false;
  if (!offers('usage_analytics')) {
    sawUnlisted = true;
    queue = [];
    return false;
  }
  if (off && sawUnlisted) {
    off = false;
    sawUnlisted = false;
  }
  return !off;
}

function add(event: UsageEvent): void {
  queue.push(event);
  if (queue.length >= FLUSH_AT) {
    void flushUsage();
  } else if (timer === null) {
    timer = setTimeout(() => void flushUsage(), FLUSH_AFTER_MS);
  }
}

/** A screen showed; the same screen twice in a row (a query string changed) counts once. */
export function trackScreen(name: string): void {
  const clean = slug(name);
  if (clean === null || clean === lastScreen) return;
  lastScreen = clean;
  if (active()) add({ kind: 'screen_opened', name: clean, at: new Date().toISOString(), id: newId() });
}

/** A write the user made went out. */
export function trackAction(name: string): void {
  const clean = slug(name);
  if (clean !== null && active()) add({ kind: 'action_used', name: clean, at: new Date().toISOString(), id: newId() });
}

/** A request took longer than `SLOW_MS`. */
export function trackSlowLoad(name: string, ms: number): void {
  const clean = slug(name);
  if (clean === null || !Number.isFinite(ms) || ms < SLOW_MS || !active()) return;
  add({ kind: 'slow_load', name: clean, at: new Date().toISOString(), id: newId(), ms: Math.min(MAX_MS, Math.round(ms)) });
}

/** Sends what waits. Whatever the answer, the batch is gone: a failure is never retried. */
export async function flushUsage(options: { keepalive?: boolean } = {}): Promise<void> {
  if (timer !== null) {
    clearTimeout(timer);
    timer = null;
  }
  if (queue.length === 0 || sender === null || !active()) return;
  const batch = queue.slice(0, 100);
  queue = queue.slice(100);
  try {
    if ((await sender(batch, { keepalive: options.keepalive ?? false })) === 404) off = true;
  } catch {
    // dropped
  }
}

/** The shell registers how to post once the session is there; `null` when it ends. */
export function setUsageSender(next: UsageSender | null): void {
  sender = next;
  if (next === null) {
    queue = [];
    if (timer !== null) clearTimeout(timer);
    timer = null;
  }
}

/** Tests: forget everything; `suspended` keeps the tracker from sending anything. */
export function resetUsage({ suspend = true }: { suspend?: boolean } = {}): void {
  if (timer !== null) clearTimeout(timer);
  timer = null;
  queue = [];
  off = false;
  sawUnlisted = false;
  lastScreen = null;
  sender = null;
  suspended = suspend;
}
