/** The automations' reads, read again now and then while shown (no push for them, docs/hub-api.md §34). */

import { queryOptions } from '@tanstack/react-query';
import { getAutomation, getAutomations, type AutomationDetail } from '../../api/automations';
import type { HubClient } from '../../api/client';

export const AUTOMATIONS_KEY = ['automations'] as const;
export const LIST_KEY = [...AUTOMATIONS_KEY, 'list'] as const;
export const detailKey = (id: string) => [...AUTOMATIONS_KEY, 'detail', id] as const;

const LIST_POLL_MS = 60_000;
const ACTIVE_POLL_MS = 10_000;

export function automationsQuery(client: HubClient) {
  return queryOptions({
    queryKey: LIST_KEY,
    queryFn: ({ signal }) => getAutomations(client, signal),
    refetchInterval: LIST_POLL_MS,
  });
}

/** Read more often while a run waits or works, so its end shows without a reload. */
function busy(detail: AutomationDetail | undefined): boolean {
  return (detail?.runs ?? []).some((run) => run.status === 'started' && (run.result.state === 'queued' || run.result.state === 'running'));
}

export function automationQuery(client: HubClient, id: string) {
  return queryOptions({
    queryKey: detailKey(id),
    queryFn: ({ signal }) => getAutomation(client, id, signal),
    refetchInterval: (query) => (busy(query.state.data) ? ACTIVE_POLL_MS : LIST_POLL_MS),
  });
}
