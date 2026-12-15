/**
 * A computer's worktrees, managed from the app (feature `sessions_worktrees`, docs/hub-api.md
 * §8.13, runner 1.14): the list with size and git state, Remove now, Delete branch. Read
 * leniently: an unknown field is skipped and an unknown value falls back.
 */

import type { HubClient } from './client';
import type { Instant } from './types';

export type RunnerState = 'ready' | 'needs_update' | 'offline' | 'none';
export type LocalState =
  | 'clean'
  | 'uncommitted'
  | 'ignored_files'
  | 'unpushed'
  | 'open_session'
  | 'other_branch'
  | 'locked'
  | 'unknown';
export type RequestState = 'queued' | 'sent' | 'done' | 'failed' | 'refused' | 'expired';

export interface WorktreePr {
  state: string | null;
  number: number | null;
  title: string | null;
}

export interface ManagedWorktree {
  id: string;
  repo: string;
  branch: string;
  name: string;
  sessions: string[];
  size_bytes: number | null;
  /** False when the size walk stopped at its time limit: a lower bound. */
  size_complete: boolean;
  last_activity: Instant | null;
  local: LocalState;
  uncommitted: number | null;
  unpushed: number | null;
  ignored_files: number | null;
  prs: WorktreePr[];
}

export interface KeptBranch {
  id: string;
  repo: string;
  branch: string;
  commits: number;
}

export interface Lost {
  uncommitted: number | null;
  unpushed: number | null;
  ignored_files: number | null;
}

export interface WorktreeRequest {
  id: string;
  kind: 'list' | 'remove' | 'delete_branch' | (string & {});
  target: string | null;
  state: RequestState;
  code: string | null;
  detail: string | null;
  freed_bytes: number | null;
  lost: Lost | null;
  created_at: Instant | null;
}

export interface ManagedWorktrees {
  machine: string;
  runner: RunnerState;
  /** The computer's own switch for removal from the app; null until its runner said it. */
  manage: 'on' | 'off' | null;
  reported_at: Instant | null;
  worktrees: ManagedWorktree[];
  branches: KeptBranch[];
  requests: WorktreeRequest[];
}

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const count = (value: unknown): number | null =>
  typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : null;
const LOCAL: readonly LocalState[] = [
  'clean',
  'uncommitted',
  'ignored_files',
  'unpushed',
  'open_session',
  'other_branch',
  'locked',
  'unknown',
];
const REQUEST: readonly RequestState[] = ['queued', 'sent', 'done', 'failed', 'refused', 'expired'];
const RUNNER: readonly RunnerState[] = ['ready', 'needs_update', 'offline', 'none'];

function pick<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

function readWorktree(raw: unknown): ManagedWorktree | null {
  const w = obj(raw);
  const id = str(w.id);
  if (!id) return null;
  return {
    id,
    repo: str(w.repo) ?? '',
    branch: str(w.branch) ?? '',
    name: str(w.name) ?? '',
    sessions: list(w.sessions).filter((s): s is string => typeof s === 'string'),
    size_bytes: count(w.size_bytes),
    size_complete: w.size_complete === true,
    last_activity: str(w.last_activity),
    local: pick(w.local, LOCAL, 'unknown'),
    uncommitted: count(w.uncommitted),
    unpushed: count(w.unpushed),
    ignored_files: count(w.ignored_files),
    prs: list(w.prs).map((pr) => {
      const p = obj(pr);
      return { state: str(p.state), number: count(p.number), title: str(p.title) };
    }),
  };
}

function readBranch(raw: unknown): KeptBranch | null {
  const b = obj(raw);
  const id = str(b.id);
  return id ? { id, repo: str(b.repo) ?? '', branch: str(b.branch) ?? '', commits: count(b.commits) ?? 0 } : null;
}

function readLost(raw: unknown): Lost | null {
  if (!raw || typeof raw !== 'object') return null;
  const l = obj(raw);
  return { uncommitted: count(l.uncommitted), unpushed: count(l.unpushed), ignored_files: count(l.ignored_files) };
}

export function readRequest(raw: unknown): WorktreeRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return {
    id,
    kind: str(r.kind) ?? 'list',
    target: str(r.target),
    state: pick(r.state, REQUEST, 'failed'),
    code: str(r.code),
    detail: str(r.detail),
    freed_bytes: count(r.freed_bytes),
    lost: readLost(r.lost),
    created_at: str(r.created_at),
  };
}

export function readWorktrees(raw: unknown): ManagedWorktrees {
  const v = obj(raw);
  return {
    machine: str(v.machine) ?? '',
    runner: pick(v.runner, RUNNER, 'none'),
    manage: v.manage === 'on' || v.manage === 'off' ? v.manage : null,
    reported_at: str(v.reported_at),
    worktrees: list(v.worktrees)
      .map(readWorktree)
      .filter((w): w is ManagedWorktree => w !== null),
    branches: list(v.branches)
      .map(readBranch)
      .filter((b): b is KeptBranch => b !== null),
    requests: list(v.requests)
      .map(readRequest)
      .filter((r): r is WorktreeRequest => r !== null),
  };
}

const enc = encodeURIComponent;
const base = (machine: string) => `/sessions/computers/${enc(machine)}`;

export async function getWorktrees(client: HubClient, machine: string, signal?: AbortSignal): Promise<ManagedWorktrees> {
  return readWorktrees(await client.request<unknown>(`${base(machine)}/worktrees`, { signal }));
}

async function started(answer: Promise<unknown>): Promise<WorktreeRequest | null> {
  return readRequest(obj(await answer).request);
}

/** Asks the computer's runner to list its worktrees again (size and git state included). */
export function refreshWorktrees(client: HubClient, machine: string): Promise<WorktreeRequest | null> {
  return started(client.request<unknown>(`${base(machine)}/worktrees/refresh`, { method: 'POST', body: {} }));
}

/** Remove now. `force` removes one with work that would be lost: a trusted app only. */
export function removeWorktree(client: HubClient, machine: string, id: string, force: boolean): Promise<WorktreeRequest | null> {
  return started(
    client.request<unknown>(`${base(machine)}/worktrees/${enc(id)}/remove`, {
      method: 'POST',
      body: { confirmed: true, ...(force ? { force: true } : {}) },
    }),
  );
}

/** Delete branch: a branch the runner kept for its unmerged commits. A trusted app only. */
export function deleteBranch(client: HubClient, machine: string, id: string): Promise<WorktreeRequest | null> {
  return started(
    client.request<unknown>(`${base(machine)}/branches/${enc(id)}/delete`, { method: 'POST', body: { confirmed: true } }),
  );
}
