/**
 * The paired device: pairing, signing out, and what a `401` does (back to pairing, with
 * "Cet appareil n’est plus appairé."). Forgetting a session also empties every copy of the
 * last device's data: the query cache, the client's ETag copies, the outbox and the service
 * worker's API cache.
 */

import { useQueryClient } from '@tanstack/react-query';
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { revokeDevice, pairDevice, type Device, type PairRequest } from '../api/devices';
import { isHubError } from '../api/errors';
import { hub, onUnauthorized } from '../api/hub';
import { outbox } from '../shared/appOutbox';
import { forgetStepUp } from './passkey';
import { tokenStore, type StoredSession } from './tokenStore';

/** Why the app shows pairing: never paired, a 401, or "Déconnecter". */
export type SignedOutReason = 'new' | 'revoked' | 'signed_out' | 'signed_out_offline';

interface SessionValue {
  session: StoredSession | null;
  device: Device | null;
  reason: SignedOutReason;
  pair: (request: PairRequest) => Promise<Device>;
  signOut: () => Promise<void>;
}

const SessionContext = createContext<SessionValue | null>(null);

function forgetServiceWorkerCopies(): void {
  try {
    navigator.serviceWorker?.controller?.postMessage({ type: 'lineup:forget-api' });
    void globalThis.caches?.delete('lineup-api');
  } catch {
    // No service worker or no Cache API: nothing kept there.
  }
}

export function SessionProvider({ children }: { children: ReactNode }) {
  const queryClient = useQueryClient();
  const [session, setSession] = useState<StoredSession | null>(() => tokenStore.get());
  const [reason, setReason] = useState<SignedOutReason>('new');

  useEffect(() => tokenStore.subscribe(setSession), []);

  const forget = useCallback(
    (why: SignedOutReason) => {
      tokenStore.set(null);
      hub.forget();
      outbox.clear();
      forgetStepUp();
      queryClient.clear();
      forgetServiceWorkerCopies();
      setReason(why);
    },
    [queryClient],
  );

  useEffect(() => onUnauthorized(() => forget('revoked')), [forget]);

  const pair = useCallback(
    async (request: PairRequest) => {
      const answer = await pairDevice(hub, request);
      hub.forget();
      outbox.clear();
      queryClient.clear();
      tokenStore.set({ token: answer.token, device: answer.device });
      return answer.device;
    },
    [queryClient],
  );

  const signOut = useCallback(async () => {
    const device = tokenStore.get()?.device;
    let reached = true;
    if (device) {
      try {
        await revokeDevice(hub, device.id);
      } catch (error) {
        // A 401 means the server had already forgotten this device.
        reached = isHubError(error, 'unauthorized');
      }
    }
    forget(reached ? 'signed_out' : 'signed_out_offline');
  }, [forget]);

  const value = useMemo<SessionValue>(
    () => ({ session, device: session?.device ?? null, reason, pair, signOut }),
    [session, reason, pair, signOut],
  );
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>;
}

export function useSession(): SessionValue {
  const value = useContext(SessionContext);
  if (!value) throw new Error('useSession needs a SessionProvider.');
  return value;
}
