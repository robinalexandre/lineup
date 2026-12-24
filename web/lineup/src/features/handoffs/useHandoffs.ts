/**
 * The notes as Handoffs shows them, and every action on them with its toast (the native
 * `HandoffsStore`, `HandoffActions` and `HandoffAssistant`). Deleting a note waits 5 s behind
 * "Annuler"; Terminer, Annuler and Restaurer show at once and are sent at once (DESIGN §4.5).
 */

import { useQuery, useQueryClient, type QueryClient } from '@tanstack/react-query';
import { useCallback, useMemo, useState } from 'react';
import type { HubResponse } from '../../api/client';
import { newIdempotencyKey } from '../../api/client';
import { isHubError, type HubError } from '../../api/errors';
import {
  deleteHandoff,
  handoffsQuery,
  moveHandoff,
  sendHandoffToAssistant,
  type Handoff,
  type HandoffMove,
  type HandoffsResponse,
} from '../../api/handoffs';
import { hub } from '../../api/hub';
import { useSession } from '../../auth/session';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useOnline } from '../../shared/hooks';
import { notesErrorMessage } from '../../shared/notesErrors';
import { inResponse, useOptimistic } from '../../shared/optimistic';
import { useStaging } from '../../shared/staging';
import { useToast } from '../../shared/toast';
import { handoffsCopy as copy } from './copy';
import { assistantFailure } from './handoffsModel';

type Cached = HubResponse<HandoffsResponse>;

/** Puts the server's answer in the list: `next` replaces the note `id` (a move may rename it). */
export function putHandoff(queryClient: QueryClient, id: string, next: Handoff | null): void {
  queryClient.setQueryData<Cached>(['handoffs'], (old) => {
    if (!old) return old;
    const others = old.data.handoffs.filter((h) => h.id !== id && h.id !== next?.id);
    return { ...old, data: { ...old.data, handoffs: next ? [next, ...others] : others } };
  });
  void queryClient.invalidateQueries({ queryKey: ['overview'] });
}

/** Whether sending the same write again can succeed, so its failure offers "Réessayer". */
export function isRetryable(error: HubError): boolean {
  return ['offline', 'timeout', 'internal', 'upstream', 'rate_limited', 'disabled', 'unknown', 'decoding'].includes(error.code);
}

/** A failed write: the server's reason when the person can act on it, else "Échec de l’envoi". */
export function writeFailure(error: HubError, fetchedAt: number): string {
  switch (error.code) {
    case 'not_found':
    case 'runs_by_itself':
    case 'changed_elsewhere':
    case 'too_large':
    case 'invalid':
    case 'rate_limited':
    case 'unauthorized':
      return errorMessage(error);
    default:
      return `${commonCopy.state.sendFailed} · ${notesErrorMessage(error, fetchedAt)}`;
  }
}

function moveToast(kind: HandoffMove): string {
  switch (kind) {
    case 'done':
      return copy.toast.done;
    case 'cancel':
      return copy.toast.canceled;
    case 'restore':
      return copy.toast.restored;
  }
}

export function useHandoffs() {
  const { session } = useSession();
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const online = useOnline();
  const query = useQuery({ ...handoffsQuery(hub), enabled: session !== null });
  const staging = useStaging<'delete'>();
  const [sendingToAssistant, setSendingToAssistant] = useState<ReadonlySet<string>>(new Set());
  const { staged } = staging;

  const data = query.data?.data;
  const handoffs = useMemo(() => (data?.handoffs ?? []).filter((h) => !staged.has(h.id)), [data, staged]);
  const readOnly = !online || (query.data?.offline ?? false) || isHubError(query.error, 'upstream');

  const failed = useCallback(
    (error: unknown, retry: () => void) => {
      if (!isHubError(error)) throw error;
      if (error.code === 'changed_elsewhere' || error.code === 'not_found') void query.refetch();
      toast.show({
        text: writeFailure(error, query.dataUpdatedAt),
        action: isRetryable(error) ? { label: commonCopy.retry, onClick: retry } : undefined,
      });
    },
    [toast, query],
  );

  /** Done, cancel and restore show at once; a refusal puts the handoff back and says why. */
  const move = useCallback(
    async (handoff: Handoff, kind: HandoffMove) => {
      const state = kind === 'done' ? 'done' : kind === 'cancel' ? 'canceled' : 'open';
      const swap = (data: HandoffsResponse, id: string, next: Handoff | null): HandoffsResponse => {
        const others = data.handoffs.filter((h) => h.id !== id && h.id !== next?.id);
        return { ...data, handoffs: next ? [next, ...others] : others };
      };
      const result = await optimistic(
        handoff.title,
        {
          key: ['handoffs'],
          apply: inResponse((data: HandoffsResponse) => swap(data, handoff.id, { ...handoff, state })),
          send: () => moveHandoff(hub, handoff.id, kind),
          settle: inResponse((data: HandoffsResponse, answer: { handoff: Handoff }) => swap(data, handoff.id, answer.handoff)),
          rollback: inResponse((data: HandoffsResponse) => swap(data, handoff.id, handoff)),
          invalidate: [['overview']],
        },
        { reason: (error) => (isHubError(error) ? writeFailure(error, query.dataUpdatedAt) : commonCopy.error.unknown) },
      );
      if (result.ok) {
        const undo = { label: copy.toast.undo, onClick: () => void move({ ...handoff, state }, 'restore') };
        toast.show({ text: moveToast(kind), action: kind === 'restore' ? undefined : undo });
      }
      if (!result.ok && isHubError(result.error) && (result.error.code === 'changed_elsewhere' || result.error.code === 'not_found')) {
        void query.refetch();
      }
    },
    [optimistic, toast, query],
  );

  const sendDelete = useCallback(
    async (handoff: Handoff) => {
      try {
        await deleteHandoff(hub, handoff.id, handoff.rev);
        putHandoff(queryClient, handoff.id, null);
      } catch (error) {
        failed(error, () => void sendDelete(handoff));
      } finally {
        staging.release(handoff.id);
      }
    },
    [queryClient, staging, failed],
  );

  const sendToAssistant = useCallback(
    async (handoff: Handoff, key = newIdempotencyKey()) => {
      setSendingToAssistant((current) => new Set(current).add(handoff.id));
      try {
        const sent = await sendHandoffToAssistant(hub, handoff.id, handoff.rev, key);
        putHandoff(queryClient, handoff.id, sent.handoff);
        toast.show({ text: sent.started ? copy.toast.sentToAssistant(sent.job) : copy.toast.alreadySentToAssistant(sent.job) });
      } catch (error) {
        if (!isHubError(error)) throw error;
        const reason = assistantFailure(error.code);
        if (reason) toast.show({ text: reason });
        else failed(error, () => void sendToAssistant(handoff, key));
      } finally {
        setSendingToAssistant((current) => {
          const next = new Set(current);
          next.delete(handoff.id);
          return next;
        });
      }
    },
    [queryClient, toast, failed],
  );

  const actions = useMemo(
    () => ({
      done: (handoff: Handoff) => void move(handoff, 'done'),
      cancel: (handoff: Handoff) => void move(handoff, 'cancel'),
      restore: (handoff: Handoff) => void move(handoff, 'restore'),
      delete: (handoff: Handoff) => {
        staging.stage(handoff.id, 'delete', () => void sendDelete(handoff));
        toast.show({ text: copy.toast.deleted, action: { label: copy.toast.undo, onClick: () => staging.undo(handoff.id) } });
      },
      sendToAssistant: (handoff: Handoff) => void sendToAssistant(handoff),
      copyCommand: (command: string) => {
        void navigator.clipboard?.writeText(command).then(
          () => toast.show({ text: copy.toast.commandCopied }),
          () => undefined,
        );
      },
      undoLast: () => staging.undoLast(),
    }),
    [move, sendDelete, sendToAssistant, staging, toast],
  );

  return { query, data, handoffs, readOnly, actions, sendingToAssistant, staged };
}
