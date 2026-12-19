/**
 * The worker sessions a session started with the `lineup` command of its computer, and the
 * settings that allow it (docs/hub-api.md §8.24).
 */

import type { HubClient } from './client';
import { offers } from '../shared/assistant';

/** `asking` waits for its coordinator's answer, `silent` ended without a report. */
export type WorkerState = 'running' | 'asking' | 'done' | 'blocked' | 'silent' | 'stopped';

export interface SessionWorker {
  id: string;
  /** Its session's title, or the first line of what it was asked. */
  title: string | null;
  agent: string | null;
  branch: string | null;
  /** Its session is still kept on the hub, so it opens. */
  there: boolean;
  state: WorkerState | string;
  run: 'queued' | 'running' | null;
  /** Why it is silent or stopped. */
  ended: string | null;
  outcome: 'done' | 'blocked' | 'ask' | null;
  /** Written by the worker's agent: shown as text only. */
  report: string | null;
  depth: number;
  created_at: string;
  reported_at: string | null;
}

export interface WorkersDock {
  /** The session that started this one, when it is a worker. */
  coordinator: { id: string; title: string | null } | null;
  workers: SessionWorker[];
  running: number;
  total: number;
  limits: WorkerLimits;
}

export interface WorkerLimits {
  max_parallel: number;
  max_depth: number;
  max_total: number;
}

export type WorkerLimit = keyof WorkerLimits;

export interface WorkerMachine {
  machine: string;
  enabled: boolean;
  runner: 'ready' | 'needs_update' | 'offline' | 'none' | string;
  /** The computer's own switch, null until its runner said it. */
  allowed: boolean | null;
}

export interface WorkersSettings extends WorkerLimits {
  computers: string[];
  machines: WorkerMachine[];
  ranges: Record<WorkerLimit, { min: number; max: number }>;
}

/** The hub runs workers; absent from a hub that predates them. */
export function offersWorkers(): boolean {
  return offers('sessions_workers');
}

const path = (sessionId: string) => `/sessions/${encodeURIComponent(sessionId)}/workers`;

export function getWorkers(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<WorkersDock> {
  return client.request<WorkersDock>(path(sessionId), { signal });
}

/** Stops one worker, or every one at work under the session. Any paired app may. */
export function stopWorkers(client: HubClient, sessionId: string, worker?: string): Promise<WorkersDock> {
  return client.request<WorkersDock>(`${path(sessionId)}/stop`, { method: 'POST', body: worker ? { worker } : {} });
}

export function getWorkersSettings(client: HubClient, signal?: AbortSignal): Promise<WorkersSettings> {
  return client.request<WorkersSettings>('/sessions/workers/settings', { signal });
}

/** A browser turns a computer off and lowers a limit; the rest is a trusted Apple app's. */
export function setWorkersSettings(
  client: HubClient,
  change: { machine: string; enabled: boolean } | Partial<WorkerLimits>,
): Promise<WorkersSettings> {
  return client.request<WorkersSettings>('/sessions/workers/settings', { method: 'PUT', body: change });
}
