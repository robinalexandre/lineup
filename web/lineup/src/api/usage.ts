/**
 * Usage analytics (docs/hub-api.md §35): the events the app sends of its own use, the summary
 * Réglages shows, and what is kept. All of it stays on the user's own hub.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export const RETENTION_OPTIONS = [7, 30, 90, 180, 365] as const;
export const SUMMARY_DAYS = [7, 30, 90] as const;

export interface UsageSettings {
  retention_days: number;
  retention_options: number[];
  kinds: string[];
  max_batch: number;
  slow_ms: number;
  events: number;
  since: string | null;
}

export interface Counted {
  name: string;
  count: number;
}

export interface Ranked {
  most: Counted[];
  least: Counted[];
}

export interface SlowLoad {
  name: string;
  count: number;
  median_ms: number;
  p90_ms: number;
  max_ms: number;
}

export interface NotificationFollow {
  name: string;
  opened: number;
  followed: number;
}

export interface UsageSummary {
  days: number;
  events: number;
  first_event_at: string | null;
  screens: Ranked;
  actions: Ranked;
  slow: SlowLoad[];
  notifications: NotificationFollow[];
}

export const usageSettingsQuery = (client: HubClient) =>
  queryOptions({
    queryKey: ['usage', 'settings'] as const,
    queryFn: () => client.request<UsageSettings>('/usage/settings'),
    retry: false,
  });

export const usageSummaryQuery = (client: HubClient, days: number) =>
  queryOptions({
    queryKey: ['usage', 'summary', days] as const,
    queryFn: () => client.request<UsageSummary>('/usage/summary', { query: { days } }),
    retry: false,
  });

export function setRetention(client: HubClient, days: number): Promise<UsageSettings> {
  return client.request<UsageSettings>('/usage/settings', { method: 'PUT', body: { retention_days: days } });
}

/** Forgets every event; gone for good. */
export async function clearUsage(client: HubClient): Promise<void> {
  await client.request<undefined>('/usage', { method: 'DELETE' });
}

/** A batch of events; returns the status, `0` when it did not get there. Never throws. */
export async function postUsage(
  client: HubClient,
  events: unknown[],
  options: { keepalive?: boolean } = {},
): Promise<number> {
  try {
    await client.request<{ stored: number }>('/usage/events', {
      method: 'POST',
      body: { events },
      idempotencyKey: false,
      keepalive: options.keepalive ?? false,
    });
    return 200;
  } catch (error) {
    const status = (error as { status?: unknown } | null)?.status;
    return typeof status === 'number' ? status : 0;
  }
}
