/** Reminders (docs/hub-api.md §6.1): the list, one reminder, and every write on them. */

import { queryOptions } from '@tanstack/react-query';
import type { OutboxRequest } from '../shared/outbox';
import { newIdempotencyKey, type HubClient, type HubResponse } from './client';
import type { Reminder } from './overview';
import type { LocalDay, LocalMoment, Sources, Space } from './types';

export type { Reminder } from './overview';

export type ReminderState = 'due' | 'later' | 'expired' | 'past';

export interface RemindersResponse {
  reminders: Reminder[];
  /** The groups of the open reminders, for the form's suggestions. */
  groups: string[];
  sources: Sources;
}

/** The body of `POST /reminders` and `PUT /reminders/{id}`. */
export interface ReminderForm {
  title: string;
  on: LocalMoment;
  until: LocalDay | null;
  every: string | null;
  times: string[] | null;
  group: string | null;
  details: string;
  space: Space;
}

const path = (id: string) => `/reminders/${encodeURIComponent(id)}`;

/** Every reminder of both spaces, the closed ones of the last 60 days included. */
export function listReminders(client: HubClient): Promise<HubResponse<RemindersResponse>> {
  return client.send<RemindersResponse>('/reminders', { query: { include: 'past' } });
}

export function remindersQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['reminders'] as const,
    queryFn: () => listReminders(client),
    staleTime: 30_000,
    refetchInterval: 60_000,
  });
}

export function getReminder(client: HubClient, id: string) {
  return client.request<{ reminder: Reminder }>(path(id));
}

/**
 * The writes the outbox may replay: a create with its key, an update on top of the `rev` the
 * form was opened on (a change made elsewhere answers `412`).
 */
export const reminderRequests = {
  create: (form: ReminderForm, key: string): OutboxRequest => ({ method: 'POST', path: '/reminders', body: form, idempotencyKey: key }),
  update: (id: string, form: ReminderForm, rev: string): OutboxRequest => ({ method: 'PUT', path: path(id), body: form, ifMatch: rev }),
};

export function createReminder(client: HubClient, form: ReminderForm, key = newIdempotencyKey()) {
  return client.request<{ reminder: Reminder }>('/reminders', { method: 'POST', body: form, idempotencyKey: key });
}

/** One-off or `stop`: moved to Terminés. Repeating: done for today. */
export function markReminderDone(client: HubClient, id: string, stop = false) {
  return client.request<{ reminder: Reminder }>(`${path(id)}/done`, { method: 'POST', body: { stop } });
}

export function snoozeReminder(client: HubClient, id: string, on: LocalMoment) {
  return client.request<{ reminder: Reminder }>(`${path(id)}/snooze`, { method: 'POST', body: { on } });
}

export function restoreReminder(client: HubClient, id: string) {
  return client.request<{ reminder: Reminder }>(`${path(id)}/restore`, { method: 'POST' });
}

/** `rev` names which of two notes of one id goes (§6 "One id, two notes"). */
export function deleteReminder(client: HubClient, id: string, rev?: string) {
  return client.request<void>(path(id), { method: 'DELETE', ...(rev ? { ifMatch: rev } : {}) });
}
