/**
 * A session's pull request, watched (docs/hub-api.md §8.13): the PR's news as lines of the
 * transcript, and the per-session switch that fixes failed checks by itself, capped.
 */

import type { HubClient } from './client';
import { offers } from '../shared/assistant';

export const DEFAULT_ATTEMPTS = 2;
export const MAX_ATTEMPTS = 5;

/** Why the switch turned itself off. */
export type CiWatchStop =
  | 'cap_reached'
  | 'conflict'
  | 'merged'
  | 'closed'
  | 'send_refused'
  | 'not_trusted'
  | 'no_pr'
  | 'session_gone';

export interface CiWatch {
  enabled: boolean;
  max_attempts: number;
  attempts: number;
  since: string | null;
  stopped: CiWatchStop | null;
  has_open_pr: boolean;
}

export type CiWatchKind =
  | 'check_failed'
  | 'checks_passed'
  | 'review'
  | 'conflict'
  | 'merged'
  | 'closed'
  | 'auto_send'
  | 'auto_stop';

/** One line of the transcript; a field is there only for the kinds that carry it. */
export interface CiWatchEvent {
  id: number;
  at: string;
  kind: CiWatchKind;
  repo?: string;
  number?: number;
  url?: string;
  check?: string;
  author?: string;
  verdict?: 'approved' | 'changes_requested' | 'commented';
  count?: number;
  reason?: string;
  attempt?: number;
  max_attempts?: number;
  attempts?: number;
}

export interface CiWatchState {
  watch: CiWatch;
  events: CiWatchEvent[];
}

/** The hub watches the PRs of sessions; absent from a hub that predates it. */
export function offersCiWatch(): boolean {
  return offers('sessions_ci_watch');
}

const path = (sessionId: string) => `/sessions/${encodeURIComponent(sessionId)}/ci-watch`;

export function getCiWatch(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<CiWatchState> {
  return client.request<CiWatchState>(path(sessionId), { signal });
}

/** Turning it on needs a trusted app (a passkey check in a browser); turning it off, any paired one. */
export function setCiWatch(client: HubClient, sessionId: string, enabled: boolean, maxAttempts: number): Promise<CiWatchState> {
  return client.request<CiWatchState>(path(sessionId), {
    method: 'PUT',
    body: { enabled, max_attempts: maxAttempts },
    idempotencyKey: false,
  });
}
