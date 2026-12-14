/**
 * The server's updates (`GET`/`PUT /updates`, `POST /updates/install`, docs/hub-api.md §24):
 * API level 2. A server below it, or one answering `404`, has none: the app shows nothing.
 */

import { queryOptions } from '@tanstack/react-query';
import { language } from '../shared/i18n';
import type { HubClient } from './client';

export const UPDATES_LEVEL = 2;
export const MODES = ['ask', 'auto', 'never'] as const;
export type UpdateMode = (typeof MODES)[number];

export interface UpdateStatus {
  /** `done`, `rolled_back`, `failed`, `broken`, or a step under way; another one a later hub adds. */
  state: string;
  version: string | null;
  from: string | null;
  /** `download`, `unhealthy`, `daily_limit`, `refused`, `busy`, or null (an older server); another one a later hub adds. */
  reason: string | null;
  /** With `daily_limit`: when a try is allowed again. Absent on an older server. */
  retry_at?: string | null;
  at: string;
}

export interface Updates {
  /** `ask`, `auto`, `never`, or one a later hub adds. */
  mode: string;
  default_mode: string;
  current: string;
  latest: { version: string; published_at: string | null; notes: string[] } | null;
  /** False: the server is updated by hand. */
  installable: boolean;
  installing: boolean;
  /** While the server's daily limit holds: when Install works again. Absent on an older server. */
  retry_at?: string | null;
  status: UpdateStatus | null;
  checked_at: string | null;
}

export function updatesQuery(client: HubClient) {
  const lang = language();
  return queryOptions({
    queryKey: ['updates', lang] as const,
    queryFn: () => client.request<Updates>('/updates', { query: { lang } }),
  });
}

export function setUpdateMode(client: HubClient, mode: UpdateMode): Promise<Updates> {
  return client.request<Updates>('/updates', { method: 'PUT', query: { lang: language() }, body: { mode } });
}

export function installUpdate(client: HubClient, version: string): Promise<Updates> {
  return client.request<Updates>('/updates/install', { method: 'POST', query: { lang: language() }, body: { version } });
}

export function isMode(value: string): value is UpdateMode {
  return (MODES as readonly string[]).includes(value);
}
