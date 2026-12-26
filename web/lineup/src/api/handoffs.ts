/** Handoffs (docs/hub-api.md §6.2): the list, one note, and every write on them. */

import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient, type HubResponse } from './client';
import type { LocalMoment, Sources, Space } from './types';

export type HandoffState = 'open' | 'done' | 'canceled';
export type HandoffStatus = 'queued' | 'running' | 'done' | 'needs-you' | 'failed';
export type HandoffScope = 'read' | 'review' | 'edit' | 'push';

export interface Handoff {
  id: string;
  rev: string;
  space: Space;
  state: HandoffState | (string & {});
  title: string;
  from: string | null;
  date: LocalMoment | null;
  repo: string | null;
  branch: string | null;
  for: string | null;
  run: string | null;
  scope: HandoffScope | (string & {}) | null;
  status: HandoffStatus | (string & {}) | null;
  run_by: string | null;
  started: LocalMoment | null;
  ended: LocalMoment | null;
  closed: LocalMoment | null;
  editable: boolean;
  signed: boolean;
  waits_for_you: boolean;
  assistant_job: string | null;
  /** The coding session started from it (feature `handoff_sessions`); absent on an older hub. */
  coding_session?: string | null;
  body: string;
}

export interface HandoffsResponse {
  handoffs: Handoff[];
  /** The `owner/name` repos the notes name, for the form's suggestions. */
  repos: string[];
  sources: Sources;
}

export interface NewHandoff {
  title: string;
  repo: string | null;
  branch: string | null;
  goal: string;
  where_it_stands: string | null;
  next_steps: string;
  space: Space;
}

export interface SentToAssistant {
  handoff: Handoff;
  job: string;
  /** False when the note had a job already: that one is answered, nothing started. */
  started: boolean;
}

const path = (id: string) => `/handoffs/${encodeURIComponent(id)}`;

/** Every note, the done ones of the last 60 days included. */
export function listHandoffs(client: HubClient): Promise<HubResponse<HandoffsResponse>> {
  return client.send<HandoffsResponse>('/handoffs', { query: { include: 'done' } });
}

export function handoffsQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['handoffs'] as const,
    queryFn: () => listHandoffs(client),
    staleTime: 30_000,
    refetchInterval: 60_000,
  });
}

export function getHandoff(client: HubClient, id: string) {
  return client.request<{ handoff: Handoff }>(path(id));
}

export function createHandoff(client: HubClient, note: NewHandoff, key = newIdempotencyKey()) {
  return client.request<{ handoff: Handoff }>('/handoffs', { method: 'POST', body: note, idempotencyKey: key });
}

export function updateHandoff(client: HubClient, id: string, edit: { title: string; body: string }, rev: string) {
  return client.request<{ handoff: Handoff }>(path(id), { method: 'PUT', body: edit, ifMatch: rev });
}

export type HandoffMove = 'done' | 'cancel' | 'restore';

export function moveHandoff(client: HubClient, id: string, move: HandoffMove) {
  return client.request<{ handoff: Handoff }>(`${path(id)}/${move}`, { method: 'POST' });
}

/** The same key on every try, so a reply sent again is not added twice. */
export function replyToHandoff(client: HubClient, id: string, text: string, key = newIdempotencyKey()) {
  return client.request<{ handoff: Handoff }>(`${path(id)}/reply`, {
    method: 'POST',
    body: { text },
    idempotencyKey: key,
  });
}

export function sendHandoffToAssistant(client: HubClient, id: string, rev: string, key = newIdempotencyKey()) {
  return client.request<SentToAssistant>(`${path(id)}/assistant`, { method: 'POST', ifMatch: rev, idempotencyKey: key });
}

export interface HandoffSessionStart {
  /** The computer the session runs on. */
  for: string;
  agent: string;
  folder: string;
  scope: HandoffScope;
  /** The user accepted that this agent may act without asking (OpenCode, Cursor CLI). */
  confirm_unasked?: true;
}

/** Starts a coding session on the note, against the version shown (feature `handoff_sessions`). */
export function startHandoffSession(client: HubClient, id: string, start: HandoffSessionStart, rev: string, key = newIdempotencyKey()) {
  return client.request<{ handoff: Handoff; session_id: string; started: boolean }>(`${path(id)}/session`, {
    method: 'POST',
    body: start,
    ifMatch: rev,
    idempotencyKey: key,
  });
}

/** The computers whose handoff runner published its key (feature `handoff_signing`). */
export function getHandoffTrust(client: HubClient) {
  return client.request<{ computers: { computer: string; published: boolean }[] }>('/handoff-trust');
}

export function deleteHandoff(client: HubClient, id: string, rev?: string) {
  return client.request<void>(path(id), { method: 'DELETE', ...(rev ? { ifMatch: rev } : {}) });
}
