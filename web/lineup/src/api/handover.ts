/**
 * Handing a session over to another agent, and continuing it after its usage limit resets
 * (docs/hub-api.md §8.16).
 */

import { newIdempotencyKey, type HubClient } from './client';
import { offers } from '../shared/assistant';

export type ContinuationState = 'offered' | 'queued' | 'sent' | 'skipped' | 'failed';

export interface Continuation {
  state: ContinuationState;
  origin: 'setting' | 'choice' | 'offer';
  window: 'five_hour' | 'seven_day';
  resets_at: string;
  run_at: string;
  detail: string | null;
}

export interface LinkedSession {
  id: string;
  title: string | null;
  agent: string | null;
  kind: string;
  at: string;
}

export interface Handover {
  continued_from: LinkedSession | null;
  continued_in: LinkedSession[];
  continuation: Continuation | null;
  continue_after_reset: boolean;
}

/** The hub hands sessions over; absent from a hub that predates it. */
export function offersHandover(): boolean {
  return offers('sessions_handoff');
}

const path = (sessionId: string, tail: string) => `/sessions/${encodeURIComponent(sessionId)}/${tail}`;

export function getHandover(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<Handover> {
  return client.request<Handover>(path(sessionId, 'handover'), { signal });
}

/** Any paired app may cancel what waits for the reset. */
export function cancelContinuation(client: HubClient, sessionId: string): Promise<Handover> {
  return client.request<Handover>(path(sessionId, 'continuation'), { method: 'DELETE', idempotencyKey: false });
}

/** A new session in the same folder or worktree for another agent; a trusted device's, as a start is. */
export function handOff(client: HubClient, sessionId: string, agent: string, key = newIdempotencyKey()) {
  return client.request<{ command: { session_id: string }; continued_from: string }>(path(sessionId, 'handoff'), {
    method: 'POST',
    body: { agent },
    idempotencyKey: key,
  });
}
