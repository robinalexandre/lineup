/**
 * Optimistic writes (DESIGN §4.5): the cached answer changes at once (`apply`), the request goes
 * out, the server's answer is folded in (`settle`); when the server refuses or the request
 * fails, the change is taken back and the toast says why in one line. A write that names its
 * request in `queue` (safe to replay) and cannot reach the server waits in the outbox instead,
 * still shown (`shared/outbox.ts`); any other write that cannot go is rolled back with "Hors
 * ligne".
 */

import { useQueryClient, type QueryClient, type QueryKey } from '@tanstack/react-query';
import { useCallback } from 'react';
import type { HubResponse } from '../api/client';
import { isHubError } from '../api/errors';
import { outbox as appOutbox } from './appOutbox';
import { commonCopy, errorMessage } from './copy';
import { isReplaySafe, queuesWrite, type Outbox, type OutboxEntry, type OutboxRequest } from './outbox';
import { useToast } from './toast';
import { trackAction } from './usage';

/**
 * `T` is what the query caches: the bare value, or a `HubResponse` for the routes read through
 * `HubClient.get` (wrap their changes with `inResponse`).
 */
export interface OptimisticWrite<T, R> {
  /** The query whose cached answer the write changes. */
  key: QueryKey;
  apply: (data: T) => T;
  /** Sends the write; without it, `queue.request` is sent as it is. */
  send?: () => Promise<R>;
  /**
   * The write as a request the outbox can replay: a create with its `Idempotency-Key`, or a
   * write that sets a value. Offline, it waits in the outbox and stays shown.
   */
  queue?: { request: OutboxRequest; refresh?: QueryKey[] };
  settle?: (data: T, answer: R) => T;
  /**
   * Takes this write back from the data as it is now. Without it, the data from before is put
   * back when nothing else changed it meanwhile, and fetched again otherwise.
   */
  rollback?: (data: T, before: T) => T;
  /** Queries to refetch once the server took the write (Aujourd'hui counts, say). */
  invalidate?: QueryKey[];
}

/** A change of the data inside a cached `HubResponse`. */
export function inResponse<T, A extends unknown[]>(change: (data: T, ...rest: A) => T) {
  return (response: HubResponse<T>, ...rest: A): HubResponse<T> => ({ ...response, data: change(response.data, ...rest) });
}

/** What a write without `queue` gives: it was sent, or it was taken back. */
export type SentResult<R> = { ok: true; answer: R; queued?: undefined } | { ok: false; error: unknown };

export type OptimisticResult<R> =
  | SentResult<R>
  /** It could not reach the server and waits in the outbox; the screen keeps the change. */
  | { ok: true; queued: OutboxEntry; answer?: undefined };

/** `useOptimistic`'s writer: only a write with `queue` can come back queued. */
export interface RunOptimistic {
  <T, R>(label: string, write: OptimisticWrite<T, R> & { queue?: undefined }, options?: OptimisticOptions): Promise<SentResult<R>>;
  <T, R>(label: string, write: OptimisticWrite<T, R>, options?: OptimisticOptions): Promise<OptimisticResult<R>>;
}

export interface MutateOptions {
  /** The outbox's name of the write ("Rappel « Pain »"). */
  label?: string;
  outbox?: Outbox;
}

export async function mutateOptimistic<T, R>(
  queryClient: QueryClient,
  write: OptimisticWrite<T, R>,
  { label = '', outbox = appOutbox }: MutateOptions = {},
): Promise<OptimisticResult<R>> {
  await queryClient.cancelQueries({ queryKey: write.key });
  const before = queryClient.getQueryData<T>(write.key);
  let shown: T | undefined;
  if (before !== undefined) {
    queryClient.setQueryData<T>(write.key, write.apply(before));
    shown = queryClient.getQueryData<T>(write.key);
  }
  try {
    const sent = write.queue
      ? await sendOrQueue<R>(write.queue.request, label, write.queue.refresh ?? [write.key, ...(write.invalidate ?? [])], { outbox, send: write.send })
      : { answer: await write.send!() };
    if ('queued' in sent) return { ok: true, queued: sent.queued };
    const answer = sent.answer;
    if (write.settle) {
      const settle = write.settle;
      queryClient.setQueryData<T>(write.key, (old) => (old === undefined ? old : settle(old, answer)));
    }
    for (const key of write.invalidate ?? []) void queryClient.invalidateQueries({ queryKey: key });
    return { ok: true, answer };
  } catch (error) {
    if (before !== undefined) {
      const now = queryClient.getQueryData<T>(write.key);
      if (write.rollback && now !== undefined) {
        queryClient.setQueryData<T>(write.key, write.rollback(now, before));
      } else if (now === shown) {
        queryClient.setQueryData<T>(write.key, before);
      } else {
        void queryClient.invalidateQueries({ queryKey: write.key });
      }
    }
    return { ok: false, error };
  }
}

export type SendOrQueue<R> = { answer: R } | { queued: OutboxEntry };

/**
 * Sends a write that is safe to replay; when it cannot reach the hub it waits in the outbox
 * instead of failing. A write on an item with a queued write goes after it, so the two keep
 * their order. A form that waits for the hub's answer (a reminder, a meal, a session logged) uses
 * it directly: it closes on `queued` as it does on the answer. `send` replaces the plain request
 * for the first try (a call that also reads headers); it must send the same request.
 */
export async function sendOrQueue<R>(
  request: OutboxRequest,
  label: string,
  refresh: QueryKey[],
  { outbox = appOutbox, send }: { outbox?: Outbox; send?: (() => Promise<R>) | undefined } = {},
): Promise<SendOrQueue<R>> {
  const safe = isReplaySafe(request);
  if (safe && outbox.hasPending(request.path)) {
    await outbox.flush();
    if (outbox.hasPending(request.path)) return { queued: outbox.enqueue(request, label, refresh) };
  }
  try {
    return { answer: await (send ?? (() => outbox.send<R>(request)))() };
  } catch (error) {
    if (safe && queuesWrite(error)) return { queued: outbox.enqueue(request, label, refresh) };
    throw error;
  }
}

/** Why a write was taken back, in one line. */
export function rollbackReason(error: unknown): string {
  if (!isHubError(error)) return commonCopy.error.unknown;
  return errorMessage(error);
}

/** The toast's line: "Rappel « Pain » : pas enregistré · Hors ligne." */
export function rollbackLine(label: string, error: unknown): string {
  return commonCopy.state.rolledBack(label, rollbackReason(error));
}

const RETRYABLE = new Set(['offline', 'timeout', 'internal', 'upstream', 'rate_limited', 'unknown']);

export interface OptimisticOptions {
  /** Leave "Réessayer" out of the toast. */
  retry?: boolean;
  /** The one-line reason, for a screen with its own wording of an error. */
  reason?: (error: unknown) => string;
  /** The write's kind for the usage summary ("reminder_done"): a slug, counted once it went out. */
  action?: string;
}

/**
 * `mutateOptimistic` with the toast: a rolled-back write says so, with "Réessayer" when trying
 * again can help; a queued one says it waits to be sent.
 */
export function useOptimistic(): RunOptimistic {
  const queryClient = useQueryClient();
  const toast = useToast();
  return useCallback(
    async function run<T, R>(label: string, write: OptimisticWrite<T, R>, options: OptimisticOptions = {}): Promise<OptimisticResult<R>> {
      const result = await mutateOptimistic(queryClient, write, { label });
      if (result.ok && options.action) trackAction(options.action);
      if (result.ok && result.queued) toast.show({ text: commonCopy.state.queued(label) });
      if (!result.ok) {
        const retryable = options.retry !== false && (!isHubError(result.error) || RETRYABLE.has(result.error.code));
        const reason = options.reason ? options.reason(result.error) : rollbackReason(result.error);
        toast.show({
          text: commonCopy.state.rolledBack(label, reason),
          ...(retryable ? { action: { label: commonCopy.retry, onClick: () => void run(label, write, options) } } : {}),
        });
      }
      return result;
    },
    [queryClient, toast],
  ) as RunOptimistic;
}
