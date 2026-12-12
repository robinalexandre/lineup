/**
 * "Needs you" on the web (docs/hub-api.md §5.1, DESIGN §5): a row of À traiter opened here is
 * read on every device. The read is optimistic: the dot goes at once, and a refused write
 * brings it back without a toast, since nothing the person asked for failed.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useCallback } from 'react';
import type { HubResponse } from '../../api/client';
import { hub } from '../../api/hub';
import { isUnseen, markSeen, withSeen } from '../../api/needsYou';
import { overviewQuery, type AttentionItem, type Overview } from '../../api/overview';
import { offers } from '../../shared/assistant';
import { inResponse, mutateOptimistic } from '../../shared/optimistic';

/** Whether the hub keeps what was opened, and so draws a row's dot from it. */
export function needsYouOffered(): boolean {
  return offers('needs_you');
}

/** The dot of a row of À traiter: not opened yet where the hub says so, else its own unread. */
export function attentionUnread(item: AttentionItem): boolean {
  return item.seen === undefined ? item.unread : isUnseen(item);
}

export function useOpenRow(): (item: AttentionItem) => void {
  const queryClient = useQueryClient();
  return useCallback(
    (item: AttentionItem) => {
      if (!needsYouOffered() || !isUnseen(item) || item.version === undefined) return;
      void mutateOptimistic<HubResponse<Overview>, { seen: string[] }>(queryClient, {
        key: overviewQuery(hub, true, offers('sessions_live_state')).queryKey,
        apply: inResponse((overview: Overview) => withSeen(overview, [item])),
        send: () => markSeen(hub, [item]),
      });
    },
    [queryClient],
  );
}
