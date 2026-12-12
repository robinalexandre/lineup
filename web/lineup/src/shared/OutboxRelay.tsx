/**
 * Sends the outbox again (`shared/outbox.ts`) while a device is signed in: at once, when the
 * browser is back online, when the window comes back to the front, and every 30 s while
 * something waits. What went, was refused or waited too long has its screen read again; a
 * refusal or an expiry says so in the toast.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useSyncExternalStore } from 'react';
import { useSession } from '../auth/session';
import { outbox as appOutbox } from './appOutbox';
import { commonCopy, errorMessage } from './copy';
import { STORAGE_KEY, type FlushResult, type Outbox } from './outbox';
import { useToast } from './toast';

export const RETRY_EVERY_MS = 30_000;

/** How many writes wait, re-rendering when it changes. */
export function usePendingWrites(outbox: Outbox = appOutbox): number {
  return useSyncExternalStore(
    (listener) => outbox.subscribe(listener),
    () => outbox.size,
    () => 0,
  );
}

export function OutboxRelay({ outbox = appOutbox }: { outbox?: Outbox }) {
  const { session } = useSession();
  const queryClient = useQueryClient();
  const toast = useToast();
  const signedIn = session !== null;

  useEffect(() => {
    if (!signedIn) return;
    let stopped = false;
    const report = (result: FlushResult) => {
      const done = [...result.sent, ...result.refused.map((refusal) => refusal.entry), ...result.expired];
      for (const key of new Set(done.flatMap((entry) => entry.refresh.map((k) => JSON.stringify(k))))) {
        void queryClient.invalidateQueries({ queryKey: JSON.parse(key) as unknown[] });
      }
      const refusal = result.refused[0];
      const expired = result.expired[0];
      if (refusal) toast.show({ text: commonCopy.state.rolledBack(refusal.entry.label, errorMessage(refusal.error)) });
      else if (expired) toast.show({ text: commonCopy.state.expired(expired.label) });
    };
    const flush = () => {
      if (stopped || outbox.size === 0) return;
      void outbox.flush().then((result) => {
        if (!stopped) report(result);
      });
    };
    const onVisible = () => {
      if (document.visibilityState === 'visible') flush();
    };
    const onStorage = (event: StorageEvent) => {
      if (event.key === STORAGE_KEY || event.key === null) outbox.changedElsewhere();
    };
    flush();
    window.addEventListener('online', flush);
    window.addEventListener('storage', onStorage);
    document.addEventListener('visibilitychange', onVisible);
    const timer = window.setInterval(flush, RETRY_EVERY_MS);
    return () => {
      stopped = true;
      window.removeEventListener('online', flush);
      window.removeEventListener('storage', onStorage);
      document.removeEventListener('visibilitychange', onVisible);
      window.clearInterval(timer);
    };
  }, [signedIn, outbox, queryClient, toast]);

  return null;
}
