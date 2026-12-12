/**
 * Optimistic writes (DESIGN §4.5): the cached answer changes at once (`apply`), the request goes
 * out, the server's answer is folded in (`settle`); when the server refuses or the request
 * fails, the change is taken back and the toast says why in one line. The web app has no outbox:
 * a write that cannot reach the server is rolled back too, with "Hors ligne".
 */

import { useQueryClient, type QueryClient, type QueryKey } from '@tanstack/react-query';
import { useCallback } from 'react';
import type { HubResponse } from '../api/client';
import { isHubError } from '../api/errors';
import { commonCopy, errorMessage } from './copy';
import { useToast } from './toast';

/**
 * `T` is what the query caches: the bare value, or a `HubResponse` for the routes read through
 * `HubClient.get` (wrap their changes with `inResponse`).
 */
export interface OptimisticWrite<T, R> {
  /** The query whose cached answer the write changes. */
  key: QueryKey;
  apply: (data: T) => T;
  send: () => Promise<R>;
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

export type OptimisticResult<R> = { ok: true; answer: R } | { ok: false; error: unknown };

export async function mutateOptimistic<T, R>(queryClient: QueryClient, write: OptimisticWrite<T, R>): Promise<OptimisticResult<R>> {
  await queryClient.cancelQueries({ queryKey: write.key });
  const before = queryClient.getQueryData<T>(write.key);
  let shown: T | undefined;
  if (before !== undefined) {
    queryClient.setQueryData<T>(write.key, write.apply(before));
    shown = queryClient.getQueryData<T>(write.key);
  }
  try {
    const answer = await write.send();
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
}

/**
 * `mutateOptimistic` with the toast: a rolled-back write says so, with "Réessayer" when trying
 * again can help.
 */
export function useOptimistic() {
  const queryClient = useQueryClient();
  const toast = useToast();
  return useCallback(
    async function run<T, R>(label: string, write: OptimisticWrite<T, R>, options: OptimisticOptions = {}): Promise<OptimisticResult<R>> {
      const result = await mutateOptimistic(queryClient, write);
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
  );
}
