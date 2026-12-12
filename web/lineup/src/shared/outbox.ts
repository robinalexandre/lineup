/**
 * The web outbox (DESIGN §4.5, the native `Outbox` of ARCHITECTURE §5): an optimistic write that
 * cannot reach the hub and is safe to replay waits here, in this browser's storage, and stays
 * shown; it is sent again, in order, when the app starts, when the browser is back online, when
 * the window comes back to the front and every 30 s while something waits.
 *
 * The rules are the native app's:
 * - only what never reached the hub is queued: no network, a timeout, or a bare `404`, `408`,
 *   `429` or `5xx` from the proxy while the agent restarts (an answer without the hub's error
 *   envelope). The hub's own refusal rolls the write back at once;
 * - a write on an item with a queued write waits behind it, so two changes keep their order;
 * - a replay the hub refuses (a `412` changed elsewhere, a `409`, a `422`) is dropped, its
 *   screen reads the hub's copy again and a toast says so. The web app has no outbox screen, so
 *   nothing stays failed in the queue;
 * - a `401` stops the flush (the session signs the device out and clears the queue).
 *
 * One rule is the web's own: a write that waited more than 24 hours is dropped without being sent
 * and said so, because the hub keeps an `Idempotency-Key` for 24 hours only (hub-api §1.3), so a
 * later replay of a create could make it twice. Only writes a caller marks safe are queued: a
 * create carries its `Idempotency-Key`, the others set a value and give the same answer twice.
 */

import type { QueryKey } from '@tanstack/react-query';
import type { HubClient, Method, QueryValue } from '../api/client';
import { isHubError, type HubError } from '../api/errors';

export interface OutboxRequest {
  method: Exclude<Method, 'GET'>;
  path: string;
  query?: Record<string, QueryValue>;
  body?: unknown;
  /** What makes a replayed create safe; a `POST` without one is never queued. */
  idempotencyKey?: string;
  ifMatch?: string;
}

export interface OutboxEntry extends OutboxRequest {
  id: string;
  /** The toast's name of the write: "Rappel « Pain »". */
  label: string;
  createdAt: number;
  attempts: number;
  /** The queries read again once the write went or was dropped. */
  refresh: QueryKey[];
}

export interface FlushResult {
  sent: OutboxEntry[];
  /** The hub refused the replay: dropped, with why. */
  refused: { entry: OutboxEntry; error: HubError }[];
  /** Waited longer than `MAX_AGE_MS`: dropped unsent. */
  expired: OutboxEntry[];
  /** The flush stopped early: still offline, the hub restarting, or the pairing gone. */
  stoppedBy?: unknown;
}

/** The hub keeps an `Idempotency-Key` and its answer this long (hub-api §1.3). */
export const MAX_AGE_MS = 24 * 60 * 60 * 1000;
export const STORAGE_KEY = 'lineup.outbox.v1';

/** The request never got the hub's own answer: the write may wait and go again. */
export function queuesWrite(error: unknown): boolean {
  if (!isHubError(error)) return false;
  if (error.code === 'offline' || error.code === 'timeout') return true;
  const fromHub = typeof error.body?.code === 'string';
  if (fromHub) return false;
  return error.status === 404 || error.status === 408 || error.status === 429 || error.status >= 500;
}

/** Whether a request may be queued at all: a `POST` must carry its key. */
export function isReplaySafe(request: OutboxRequest): boolean {
  return request.method !== 'POST' || Boolean(request.idempotencyKey);
}

/**
 * `/reminders/<id>/done` and `/reminders/<id>` touch one item; `/dev/prs/<id>` names it in three
 * segments, `/sessions/remote/commands/<id>` in four.
 */
export function sameItem(a: string, b: string): boolean {
  const item = (path: string) => {
    const segments = path.split('?')[0]!.split('/').filter(Boolean);
    const length = segments[0] === 'dev' ? 3 : segments[0] === 'sessions' && segments[1] === 'remote' ? 4 : 2;
    return segments.slice(0, length).join('/');
  };
  return item(a) === item(b);
}

export interface OutboxStorage {
  read: () => OutboxEntry[];
  write: (entries: OutboxEntry[]) => void;
}

export function localStorageOutbox(key = STORAGE_KEY): OutboxStorage {
  // A full or blocked storage keeps the queue for this page only.
  let fallback: OutboxEntry[] | null = null;
  return {
    read: () => {
      if (fallback) return fallback;
      try {
        const raw = window.localStorage.getItem(key);
        const parsed: unknown = raw ? JSON.parse(raw) : [];
        return Array.isArray(parsed) ? (parsed as OutboxEntry[]).filter((entry) => typeof entry?.id === 'string' && typeof entry.path === 'string') : [];
      } catch {
        return [];
      }
    },
    write: (entries) => {
      try {
        if (entries.length === 0) window.localStorage.removeItem(key);
        else window.localStorage.setItem(key, JSON.stringify(entries));
        fallback = null;
      } catch {
        fallback = entries;
      }
    },
  };
}

export function memoryOutbox(initial: OutboxEntry[] = []): OutboxStorage {
  let entries = initial;
  return { read: () => entries, write: (next) => (entries = next) };
}

export interface OutboxOptions {
  client: Pick<HubClient, 'send'>;
  storage?: OutboxStorage;
  now?: () => number;
  newId?: () => string;
}

export class Outbox {
  private readonly client: Pick<HubClient, 'send'>;
  private readonly storage: OutboxStorage;
  private readonly now: () => number;
  private readonly newId: () => string;
  private readonly listeners = new Set<() => void>();
  private running: Promise<FlushResult> | null = null;

  constructor(options: OutboxOptions) {
    this.client = options.client;
    this.storage = options.storage ?? memoryOutbox();
    this.now = options.now ?? Date.now;
    this.newId = options.newId ?? (() => (typeof crypto?.randomUUID === 'function' ? crypto.randomUUID() : `${Date.now()}-${Math.random()}`));
  }

  /** Read each time, so what another tab queued counts too. */
  all(): OutboxEntry[] {
    return this.storage.read();
  }

  get size(): number {
    return this.all().length;
  }

  hasPending(sameItemAs: string): boolean {
    return this.all().some((entry) => sameItem(entry.path, sameItemAs));
  }

  /** Another tab changed the queue. */
  changedElsewhere(): void {
    this.notify();
  }

  enqueue(request: OutboxRequest, label: string, refresh: QueryKey[] = []): OutboxEntry {
    if (!isReplaySafe(request)) throw new Error(`A ${request.method} without an Idempotency-Key is not safe to replay.`);
    const entry: OutboxEntry = { ...request, id: this.newId(), label, createdAt: this.now(), attempts: 0, refresh };
    this.change((entries) => [...entries, entry]);
    return entry;
  }

  /** Sign-out, revocation, a new pairing: nothing of the last device is sent. */
  clear(): void {
    this.change(() => []);
  }

  send<R>(request: OutboxRequest): Promise<R> {
    return this.client
      .send<R>(request.path, {
        method: request.method,
        query: request.query,
        body: request.body,
        idempotencyKey: request.idempotencyKey,
        ifMatch: request.ifMatch,
      })
      .then((response) => response.data);
  }

  /** Sends what waits, in order. While a flush runs, a second call gets its result. */
  flush(): Promise<FlushResult> {
    if (this.running) return this.running;
    if (this.size === 0) return Promise.resolve({ sent: [], refused: [], expired: [] });
    this.running = this.sendEach().finally(() => {
      this.running = null;
    });
    return this.running;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private async sendEach(): Promise<FlushResult> {
    const result: FlushResult = { sent: [], refused: [], expired: [] };
    const tried = new Set<string>();
    for (;;) {
      const next = this.all().find((entry) => !tried.has(entry.id));
      if (!next) return result;
      tried.add(next.id);
      if (this.now() - next.createdAt > MAX_AGE_MS) {
        this.remove(next.id);
        result.expired.push(next);
        continue;
      }
      this.change((entries) => entries.map((entry) => (entry.id === next.id ? { ...entry, attempts: entry.attempts + 1 } : entry)));
      try {
        await this.send(next);
      } catch (error) {
        if (queuesWrite(error) || !isHubError(error) || error.code === 'unauthorized') {
          result.stoppedBy = error;
          return result;
        }
        this.remove(next.id);
        result.refused.push({ entry: next, error });
        continue;
      }
      this.remove(next.id);
      result.sent.push(next);
    }
  }

  private remove(id: string): void {
    this.change((entries) => entries.filter((entry) => entry.id !== id));
  }

  /** Read, change, write: what another tab queued meanwhile is kept. */
  private change(update: (entries: OutboxEntry[]) => OutboxEntry[]): void {
    this.storage.write(update(this.storage.read()));
    this.notify();
  }

  private notify(): void {
    for (const listener of [...this.listeners]) listener();
  }
}
