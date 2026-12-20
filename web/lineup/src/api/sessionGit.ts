/**
 * Commit, push and open a pull request from a session's folder, with texts drafted from its diff
 * (`sessions_git`, docs/hub-api.md §8.19). The hub never sends a command: a request names a session
 * and what the screen read (the folder's fingerprint, the head commit). Writes need a trusted
 * device and the user's confirmation of the exact action. A hook's or a push's output, and every
 * drafted text, is data to show, never something to run.
 */

import { aboutStore } from '../shared/assistant';
import type { HubClient } from './client';

const RUNNER = ['ready', 'needs_update', 'offline', 'none'] as const;
export type GitRunner = (typeof RUNNER)[number];
const REQUEST = ['queued', 'sent', 'done', 'refused', 'failed', 'expired'] as const;
export type GitRequestState = (typeof REQUEST)[number];
export type GitRequestKind = 'state' | 'commit' | 'push' | 'draft';

export interface GitFile {
  path: string;
  status: string;
}

export interface GitState {
  branch: string | null;
  upstream: string | null;
  ahead: number | null;
  behind: number | null;
  head: string;
  fingerprint: string;
  files: GitFile[];
  truncated: boolean;
  repo: string | null;
  defaultBranch: string | null;
  commits: string[];
}

/** A drafted text: a commit message, or a pull request's title and body. */
export interface GitDraft {
  message: string | null;
  title: string | null;
  body: string | null;
}

export interface GitRequest {
  id: string;
  kind: GitRequestKind;
  state: GitRequestState;
  code: string | null;
  /** A failed hook's or a rejected push's output, redacted and cut by the hub. */
  detail: string | null;
  scope: 'commit' | 'pull_request' | null;
  draft: GitDraft | null;
}

export interface GitView {
  runner: GitRunner;
  /** The computer's own switch for git writes. */
  writes: 'on' | 'off' | null;
  state: GitState | null;
  requests: GitRequest[];
}

export interface PullDraft {
  repo: string;
  head: string;
  base: string;
  draft: boolean;
  template: boolean;
  title: string;
  body: string;
}

export interface OpenedPull {
  repo: string;
  number: number;
  url: string;
}

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);
const count = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null);
const enc = encodeURIComponent;

function pick<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

export function readGitState(raw: unknown): GitState | null {
  const s = obj(raw);
  const head = str(s.head);
  const fingerprint = str(s.fingerprint);
  if (!head || !fingerprint) return null;
  return {
    branch: str(s.branch),
    upstream: str(s.upstream),
    ahead: count(s.ahead),
    behind: count(s.behind),
    head,
    fingerprint,
    files: list(s.files).flatMap((item) => {
      const path = str(obj(item).path);
      return path ? [{ path, status: str(obj(item).status) ?? '?' }] : [];
    }),
    truncated: s.truncated === true,
    repo: str(s.repo),
    defaultBranch: str(s.default_branch),
    commits: list(s.commits).flatMap((c) => (typeof c === 'string' ? [c] : [])),
  };
}

function readDraft(raw: unknown): GitDraft | null {
  if (!raw || typeof raw !== 'object') return null;
  const d = obj(raw);
  return { message: str(d.message), title: str(d.title), body: typeof d.body === 'string' ? d.body : null };
}

export function readGitRequest(raw: unknown): GitRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return {
    id,
    kind: pick(r.kind, ['state', 'commit', 'push', 'draft'] as const, 'state'),
    state: pick(r.state, REQUEST, 'failed'),
    code: str(r.code),
    detail: str(r.detail),
    scope: r.scope === 'commit' || r.scope === 'pull_request' ? r.scope : null,
    draft: readDraft(r.draft),
  };
}

export function readGitView(raw: unknown): GitView {
  const v = obj(raw);
  return {
    runner: pick(v.runner, RUNNER, 'none'),
    writes: v.writes === 'on' || v.writes === 'off' ? v.writes : null,
    state: readGitState(v.state),
    requests: list(v.requests).map(readGitRequest).filter((r): r is GitRequest => r !== null),
  };
}

/** The hub lists `sessions_git`; an older one answers 404 on these routes. */
export function offersSessionGit(): boolean {
  return aboutStore.get().features?.includes('sessions_git') === true;
}

const base = (id: string) => `/sessions/${enc(id)}/git`;
const requestOf = (raw: unknown): GitRequest | null => readGitRequest(obj(raw).request);

export async function getGit(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<GitView> {
  return readGitView(await client.request<unknown>(base(sessionId), { signal, etag: false }));
}

/** Asks the runner to read the folder again. */
export async function refreshGit(client: HubClient, sessionId: string): Promise<GitRequest | null> {
  return requestOf(await client.request<unknown>(`${base(sessionId)}/refresh`, { method: 'POST', body: {} }));
}

export async function commitGit(client: HubClient, sessionId: string, message: string, fingerprint: string): Promise<GitRequest | null> {
  return requestOf(
    await client.request<unknown>(`${base(sessionId)}/commit`, { method: 'POST', body: { message, fingerprint, confirmed: true } }),
  );
}

/** `force` is `--force-with-lease`: its own confirmed action, never the retry of a refused push. */
export async function pushGit(client: HubClient, sessionId: string, head: string, force: boolean): Promise<GitRequest | null> {
  return requestOf(
    await client.request<unknown>(`${base(sessionId)}/push`, { method: 'POST', body: { head, force, confirmed: true } }),
  );
}

/** A text written from the folder's diff by the server's model, after the user confirmed sending it. */
export async function draftGitText(
  client: HubClient,
  sessionId: string,
  scope: { scope: 'commit'; fingerprint: string } | { scope: 'pull_request'; head: string },
): Promise<GitRequest | null> {
  return requestOf(
    await client.request<unknown>(`${base(sessionId)}/draft`, { method: 'POST', body: { ...scope, confirmed: true } }),
  );
}

export async function getPullDraft(client: HubClient, sessionId: string): Promise<PullDraft> {
  const r = obj(await client.request<unknown>(`${base(sessionId)}/pull-request/draft`, { etag: false }));
  return {
    repo: str(r.repo) ?? '',
    head: str(r.head) ?? '',
    base: str(r.base) ?? '',
    draft: r.draft === true,
    template: r.template === true,
    title: typeof r.title === 'string' ? r.title : '',
    body: typeof r.body === 'string' ? r.body : '',
  };
}

export async function openPullRequest(
  client: HubClient,
  sessionId: string,
  input: { title: string; body: string; base: string; head: string; draft: boolean },
): Promise<OpenedPull> {
  const r = obj(
    await client.request<unknown>(`${base(sessionId)}/pull-request`, {
      method: 'POST',
      body: { ...input, confirmed: true },
    }),
  );
  return { repo: str(r.repo) ?? '', number: count(r.number) ?? 0, url: str(r.url) ?? '' };
}

/** The message "Ask the session to fix" would send for a failed commit or push: for the user to read first. */
export async function getFixText(client: HubClient, sessionId: string, requestId: string): Promise<string> {
  const r = obj(await client.request<unknown>(`${base(sessionId)}/fix-draft`, { query: { request_id: requestId }, etag: false }));
  return str(r.text) ?? '';
}
