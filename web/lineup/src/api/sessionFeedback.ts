/**
 * "Envoyer à la session" (docs/hub-api.md §8.4): the server's message about a failed CI run, a
 * review comment or a conflict (`POST /sessions/remote/draft`, which writes nothing), and the
 * user's own tap that queues it for the pull request's session (`POST /sessions/remote/send`)
 * or for a new one on its branch (`POST /sessions/remote/start`). Only the fields this flow
 * reads are typed.
 */

import { aboutStore } from '../shared/assistant';
import { newIdempotencyKey, type HubClient } from './client';
import { HubError } from './errors';
import type { SessionSummary } from './overview';

export type DraftAboutKind = 'pr' | 'build';
export type FeedbackTopic = 'ci' | 'comment' | 'conflict' | 'hunk' | 'notes' | 'batch';

/** One item of a `batch` (§8.5): a failed check by name, a review comment by its line, or the conflict. */
export type BatchItem = { topic: 'ci'; check: string } | { topic: 'comment'; comment: string } | { topic: 'conflict' };

/** How many items one message holds (`hub_session_drafts.BATCH_ITEMS`). */
export const BATCH_MAX = 12;

/** A hunk of `GET /dev/prs/{id}/files`, at the head commit those files were read at. */
export interface HunkRef {
  path: string;
  index: number;
  head: string;
}

export interface SessionDraftRequest {
  about: { kind: DraftAboutKind; id: string };
  topic: FeedbackTopic;
  /** `ci` on a PR: the check's `name` as `GET /dev` serves it; the first failed one when absent. */
  check?: string;
  /** `comment`: the change's `text` exactly as `GET /dev` served it. */
  comment?: string;
  /** `hunk`: the hunk asked about, and the user's own question (none: explain it). */
  hunk?: HunkRef;
  question?: string;
  /** `batch`: 2 to `BATCH_MAX` distinct items of the PR, sent as one message. */
  items?: BatchItem[];
  /** Client only, never sent: the sheet's subject line ("3 notes sur 2 fichiers"). */
  subject?: string;
}

export type PermissionMode = 'default' | 'acceptEdits' | 'plan' | 'auto';

export interface SessionStart {
  machine: string;
  repo: string;
  branch: string | null;
}

export type NoTargetReason = 'no_computer' | 'no_folder' | 'no_branch';

export interface SessionDraft {
  topic: FeedbackTopic;
  text: string;
  repo: string | null;
  branch: string | null;
  session: SessionSummary | null;
  start: SessionStart | null;
  /** Why neither a session nor a start is offered; an unknown value reads as `no_computer`. */
  reason: string | null;
  can_send: boolean;
  refusal: string | null;
  /** The mode the message must run in (`plan` for a question: the session changes nothing). */
  permission_mode?: PermissionMode;
  /** Topic `notes` (§7.6): the notes the message holds, to mark sent once it went. */
  notes?: string[];
}

/** The part of a queued `Command` (§8.4) this flow shows. */
export interface QueuedCommand {
  id: string;
  machine: string;
  kind: 'send' | 'start';
  session_id: string;
  state: string;
  held?: string | null;
}

/** The server can say what a PR or a run tells its session: a newer server lists it. */
export function offersSessionFeedback(): boolean {
  const features = aboutStore.get().features;
  return features !== undefined && ['dev', 'sessions_remote', 'dev_to_session'].every((name) => features.includes(name));
}

/** The server can show a GitHub PR's files, and take a question about one of their hunks. */
export function offersPrFiles(): boolean {
  return aboutStore.get().features?.includes('dev_pr_files') === true;
}

/** The server reads a GitHub PR's conversation and acts in it (reply, comment, react, ready, close). */
export function offersPrActions(): boolean {
  return aboutStore.get().features?.includes('dev_pr_actions') === true;
}

/** The server lists GitHub deployments waiting for a review, and reviews them. */
export function offersDeployments(): boolean {
  return aboutStore.get().features?.includes('dev_deployments') === true;
}

/** The server can put several of a PR's items in one message to its session (`dev_batch_send`). */
export function offersBatchSend(): boolean {
  return offersSessionFeedback() && aboutStore.get().features?.includes('dev_batch_send') === true;
}

/** The server turns GitHub's auto-merge on and off (`dev_auto_merge`, with the PR actions). */
export function offersAutoMerge(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_auto_merge') === true;
}

/** The server asks and removes reviewers, edits a PR's title and description, and re-runs only a
 * run's failed jobs (`dev_pr_manage`, with the PR actions). */
export function offersPrManage(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_pr_manage') === true;
}

/** Files marked viewed, synced with GitHub (`dev_pr_viewed`). */
export function offersPrViewed(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_pr_viewed') === true;
}

/** Adding a PR to the repository's merge queue (`dev_merge_queue`). */
export function offersMergeQueue(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_merge_queue') === true;
}

/** Merging a PR before its branch rules are met, when GitHub allows it (`dev_force_merge`). */
export function offersForceMerge(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_force_merge') === true;
}

/** The stack a PR is in, and opening a PR on top of it (`dev_pr_stacks`). */
export function offersPrStacks(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_pr_stacks') === true;
}

/** Review threads resolved on GitHub once the session's next push lands (`dev_thread_resolve`). */
export function offersThreadResolve(): boolean {
  return offersPrActions() && aboutStore.get().features?.includes('dev_thread_resolve') === true;
}

export function offersHunkQuestions(): boolean {
  return offersSessionFeedback() && offersPrFiles();
}

export function draftSessionMessage(client: HubClient, request: SessionDraftRequest) {
  return client.request<SessionDraft>('/sessions/remote/draft', { method: 'POST', body: request, idempotencyKey: false });
}

const withMode = (mode: PermissionMode | undefined) => (mode ? { permission_mode: mode } : {});

export function sendToSession(client: HubClient, sessionId: string, text: string, key = newIdempotencyKey(), mode?: PermissionMode) {
  return client.request<{ command: QueuedCommand }>('/sessions/remote/send', {
    method: 'POST',
    body: { session_id: sessionId, text, ...withMode(mode) },
    idempotencyKey: key,
  });
}

export function startSession(client: HubClient, start: SessionStart, text: string, key = newIdempotencyKey(), mode?: PermissionMode) {
  return client.request<{ command: QueuedCommand }>('/sessions/remote/start', {
    method: 'POST',
    body: { machine: start.machine, repo: start.repo, ...(start.branch ? { branch: start.branch } : {}), text, ...withMode(mode) },
    idempotencyKey: key,
  });
}

/** The server's own code, kept when the client does not know it (`remote_off`, `nothing_to_send`). */
export function serverCode(error: unknown): string | null {
  if (!(error instanceof HubError)) return null;
  const raw = error.body?.code;
  return typeof raw === 'string' ? raw : error.code;
}
