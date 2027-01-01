/**
 * Payments (feature `payments`, docs/hub-api.md §45): the card the assistant may pay with on a
 * shop's site, once the user approved that purchase on its card in the chat. The number goes
 * to the hub once and never comes back: answers hold its name, last four digits and expiry.
 * Every route answers `404 not_found` while the feature is off: check `offers('payments')`.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';
import type { Instant } from './types';

export interface SavedCard {
  id: string;
  version: number;
  label: string;
  last4: string;
  /** `MM/YY`. */
  expires: string;
  added_at: Instant | null;
}

export interface Payments {
  card: SavedCard | null;
  approval_seconds: number;
  /** A card an earlier server sealed with a key kept beside it was deleted: ask for it again. */
  reenter?: boolean;
}

export interface NewCard {
  number: string;
  exp_month: number;
  exp_year: number;
  holder: string;
  label: string;
}

export function paymentsQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['payments'] as const,
    queryFn: () => client.request<Payments>('/payments', { etag: false }),
  });
}

/** Never replayed nor kept: the body holds the card's number. `422 invalid` names the field. */
export function saveCard(client: HubClient, card: NewCard) {
  return client.request<Payments>('/payments/card', { method: 'PUT', body: card, idempotencyKey: false });
}

export function deleteCard(client: HubClient) {
  return client.request<void>('/payments/card', { method: 'DELETE', idempotencyKey: false });
}

/** `12/30`, `12 / 2030` or `1230` as a month and a year; null when it is not a date. */
export function expiryOf(typed: string): { exp_month: number; exp_year: number } | null {
  const found = /^\s*(\d{1,2})\s*[/\-. ]?\s*(\d{2}|\d{4})\s*$/.exec(typed);
  if (!found) return null;
  const month = Number(found[1]);
  return month >= 1 && month <= 12 ? { exp_month: month, exp_year: Number(found[2]) } : null;
}
