/**
 * Today's one "Needs you" inbox (docs/hub-api.md §5.1): the rows the user opened, read on every
 * device (`POST /overview/seen`), and the mutes and sounds every device shares
 * (`GET`/`PUT /needs-you/settings`).
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';
import type { AttentionItem, Overview } from './overview';

export type Sound = 'default' | 'none';

export interface NeedsYouSettings {
  muted_repos: string[];
  muted_machines: string[];
  /** A sound per push category (§11.1): the system's, or none. */
  sounds: Record<string, Sound | (string & {})>;
  sound_choices: string[];
}

export const NEEDS_YOU_SETTINGS_KEY = ['needs-you-settings'] as const;

export function needsYouSettingsQuery(client: HubClient) {
  return queryOptions({
    queryKey: NEEDS_YOU_SETTINGS_KEY,
    queryFn: () => client.request<NeedsYouSettings>('/needs-you/settings'),
  });
}

/** Replaces what `change` names, the rest kept as the hub has it. */
export function putNeedsYouSettings(
  client: HubClient,
  change: Partial<Pick<NeedsYouSettings, 'muted_repos' | 'muted_machines' | 'sounds'>>,
): Promise<NeedsYouSettings> {
  return client.request<NeedsYouSettings>('/needs-you/settings', { method: 'PUT', body: change });
}

/** The rows of Today opened, at the version they were shown. */
export function markSeen(client: HubClient, items: AttentionItem[], handled = false): Promise<{ seen: string[] }> {
  // `handled` is sent only when set: a server without `needs_you_handled` never sees it.
  const body = {
    items: items.map((item) => ({ kind: item.kind, id: item.id, version: item.version ?? '', ...(handled ? { handled: true } : {}) })),
  };
  return client.request<{ seen: string[] }>('/overview/seen', { method: 'POST', body });
}

/** The row was opened at what it says now: a row of an older server has no read state. */
export function isUnseen(item: AttentionItem): boolean {
  return item.seen === false;
}

/** The overview with these rows read. */
export function withSeen(overview: Overview, rows: AttentionItem[]): Overview {
  const keys = new Set(rows.map((row) => `${row.kind}:${row.id}`));
  const attention = overview.attention.map((item) => (keys.has(`${item.kind}:${item.id}`) ? { ...item, seen: true } : item));
  const read = (space: string) => overview.attention.filter((item) => keys.has(`${item.kind}:${item.id}`) && isUnseen(item) && item.space === space).length;
  const counts = { ...overview.counts };
  if (counts.pro_unseen !== undefined) counts.pro_unseen = Math.max(0, counts.pro_unseen - read('pro'));
  if (counts.perso_unseen !== undefined) counts.perso_unseen = Math.max(0, counts.perso_unseen - read('perso'));
  if (counts.unseen !== undefined) counts.unseen = Math.max(0, counts.unseen - read('pro') - read('perso'));
  return { ...overview, attention, counts };
}

/** The rows whose repository or computer is now muted, or not. */
export function withMutes(overview: Overview, settings: Pick<NeedsYouSettings, 'muted_repos' | 'muted_machines'>): Overview {
  const repos = new Set(settings.muted_repos.map((name) => name.toLowerCase()));
  const machines = new Set(settings.muted_machines.map((name) => name.toLowerCase()));
  const attention = overview.attention.map((item) =>
    item.muted === undefined
      ? item
      : {
          ...item,
          muted: (!!item.repo && repos.has(item.repo.toLowerCase())) || (!!item.machine && machines.has(item.machine.toLowerCase())),
        },
  );
  return { ...overview, attention };
}
