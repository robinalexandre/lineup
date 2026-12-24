/** The sessions that need the user: the list's first section and the count beside "Sessions". */

import { useMemo } from 'react';
import type { SessionSummary } from '../../api/overview';
import { offers } from '../../shared/assistant';
import { useNow } from '../../shared/hooks';
import { sessionWorkStatus } from '../../shared/workStatus';
import { DEFAULT_FILTER, listEndpointFilter, splitSessions } from './model';
import { useSessionsList } from './queries';
import { usePendingPrompts } from './remote/queries';

export function useSessionsNeedingYou(): number {
  const now = useNow(60_000);
  const list = useSessionsList(listEndpointFilter(DEFAULT_FILTER, now), offers('sessions'));
  const prompts = usePendingPrompts().data;
  return useMemo(() => {
    const prompted = new Set((prompts ?? []).filter((prompt) => prompt.state === 'pending').map((prompt) => prompt.session_id));
    const own = (session: SessionSummary) => sessionWorkStatus(session, { waitingPrompts: prompted.has(session.id) ? 1 : 0 });
    const sessions = list.data?.pages.flatMap((page) => page.data.sessions ?? []) ?? [];
    const unique = [...new Map(sessions.map((session) => [session.id, session])).values()];
    return splitSessions(unique, own, false).waiting.length;
  }, [list.data, prompts]);
}
