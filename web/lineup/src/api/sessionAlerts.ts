/**
 * Each device's delivery rules for the pushes of sessions (docs/hub-api.md §11.3, feature
 * `sessions_alerts`): a switch per kind (needs you, done, failed or stopped), "only when I'm away
 * from the computer" and "not for the session I'm looking at". Kept by the hub, so this app sets
 * the rules of a phone or a Mac as well.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export interface SessionAlertRules {
  needs_you: boolean;
  done: boolean;
  failed: boolean;
  only_away: boolean;
  skip_viewed: boolean;
}

export interface SessionAlertDevice extends SessionAlertRules {
  id: string;
  name: string;
  platform: string;
  machine: string | null;
  is_me: boolean;
}

export const SESSION_ALERTS_KEY = ['session-alerts'] as const;

export function sessionAlertsQuery(client: HubClient) {
  return queryOptions({
    queryKey: SESSION_ALERTS_KEY,
    queryFn: () => client.request<{ devices: SessionAlertDevice[] }>('/sessions/alerts'),
  });
}

/** Changes the rules `change` names on one device; the others are kept by the hub. */
export function putSessionAlerts(
  client: HubClient,
  deviceId: string,
  change: Partial<SessionAlertRules>,
): Promise<{ device: SessionAlertDevice }> {
  return client.request<{ device: SessionAlertDevice }>(`/sessions/alerts/${encodeURIComponent(deviceId)}`, {
    method: 'PUT',
    body: change,
  });
}
