/**
 * Dev activity (docs/hub-api.md §7): `GET /dev`, a run's steps, a check's job, the writes to
 * the sync repo (§7.2) and the GitHub host actions (§7.3).
 */

import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient, type HubResponse } from './client';
import type { Tone } from './overview';
import type { Host, Instant, LocalDay, Sources, Space } from './types';

export type PRStatus = 'open' | 'active' | 'merged' | 'completed' | 'closed' | 'abandoned' | (string & {});
export type WaitingCode =
  | 'conflict_fix'
  | 'ci_requeue'
  | 'ci_fix'
  | 'changes_from_us'
  | 'merge_first'
  | 'ci'
  | 'review'
  | 'review_then_ci_requeue'
  | 'merge'
  | 'merged'
  | 'completed'
  | 'closed'
  | 'abandoned'
  | (string & {});
export type CIState = 'none' | 'green' | 'running' | 'failed' | (string & {});
export type CheckState = 'passed' | 'failed' | 'broken' | 'expired' | 'skipped' | 'queued' | 'running' | (string & {});
export type VoteValue =
  | 'approved'
  | 'approved with suggestions'
  | 'waiting for author'
  | 'rejected'
  | 'changes requested'
  | (string & {});
export type ChangeKind = 'comment' | 'vote' | 'status' | 'conflict' | 'check' | 'ci_green' | (string & {});

export interface Check {
  name: string;
  state: CheckState;
  required: boolean;
  link: string | null;
  can_rerun: boolean;
}

export interface Vote {
  reviewer: string;
  vote: VoteValue;
}

/** One line of what changed. `excerpt` is someone else's text: plain, never markdown. */
export interface Change {
  kind: ChangeKind;
  text: string;
  author: string | null;
  bot: boolean;
  file: string | null;
  excerpt: string | null;
}

export interface Ack {
  until: LocalDay | null;
  note: string;
  at: Instant | null;
}

export interface Parked {
  at: Instant | null;
  why: string | null;
}

export interface PullRequest {
  id: string;
  space: Space;
  host: Host;
  url: string;
  repo: string;
  number: number;
  title: string;
  description: string;
  status: PRStatus;
  source: string;
  target: string;
  after: number | null;
  conflicts: boolean;
  waiting: string;
  waiting_code: WaitingCode;
  waiting_for: number | null;
  ci: string;
  ci_state: CIState;
  checks: Check[];
  votes: Vote[];
  changes: Change[];
  unread: number;
  note: string | null;
  auto: string | null;
  reviewed: boolean;
  parked: Parked | null;
  ack: Ack | null;
  attention: boolean;
  tone: Tone;
  can_merge: boolean;
  host_actions: boolean;
  updated: Instant | null;
  checked: Instant | null;
  /** The coding sessions working on it, newest first (§7.1); absent on an older server. */
  sessions?: SessionLink[];
  /** Its issues, runs and waiting deployment (§7.1); absent on an older server. */
  related?: RelatedItem[];
}

/** What a PR, a run or an issue is related to (§7.1): `id` set when the hub lists it, opened in the app. */
export interface RelatedItem {
  kind: 'pr' | 'review' | 'issue' | 'run' | 'deployment' | 'branch' | (string & {});
  id: string | null;
  host: Host;
  repo: string;
  number: number | null;
  title: string | null;
  state: string | null;
  url: string | null;
  relation: 'closes' | 'mentions' | (string & {}) | null;
}

/** A coding session as a PR row names it (§7.1). */
export interface SessionLink {
  id: string;
  machine: string;
  title: string | null;
  branch: string | null;
  kind: string;
  last_at: Instant | null;
  open: boolean;
  state: string | null;
}

export interface ReviewRequest {
  id: string;
  space: Space;
  host: Host;
  url: string;
  repo: string;
  number: number;
  title: string;
  author: string;
  updated: Instant | null;
  host_actions: boolean;
}

export type BuildStatus =
  | 'queued'
  | 'running'
  | 'succeeded'
  | 'partially succeeded'
  | 'failed'
  | 'canceled'
  | (string & {});

export interface Build {
  id: string;
  space: Space;
  host: Host;
  url: string;
  repo: string;
  pipeline: string;
  number: string;
  branch: string;
  status: BuildStatus;
  requested_by: string;
  trigger: 'manual' | 'push' | (string & {});
  commit: string;
  queued: Instant | null;
  started: Instant | null;
  ended: Instant | null;
  stale: boolean;
  ack: Ack | null;
  attention: boolean;
  tone: Tone;
  has_steps: boolean;
  /** Its pull request, or its branch (§7.1); absent on an older server. */
  related?: RelatedItem[];
}

export type StepState = 'succeeded' | 'issues' | 'failed' | 'canceled' | 'skipped' | 'running' | 'queued' | (string & {});

export interface BuildStep {
  name: string;
  job: string;
  state: StepState;
  errors: string[];
}

/** `GET /dev/builds/{id}`: the steps a computer kept, or those the hub reads on GitHub (`live`). */
export interface BuildDetail {
  build: Build;
  steps: BuildStep[];
  steps_available?: boolean;
  live?: boolean;
  ended?: boolean;
  fetched?: Instant;
  steps_error?: string;
}

export interface Issue {
  id: string;
  space: Space;
  url: string;
  owner: string;
  repo: string;
  number: number;
  title: string;
  author: string;
  state: 'open' | 'closed' | (string & {});
  reason: string;
  labels: string[];
  comments: number;
  changes: Change[];
  unread: number;
  updated: Instant | null;
  closed: Instant | null;
  /** The pull requests that close or mention it (§7.1); absent on an older server. */
  related?: RelatedItem[];
}

export interface RecentPR {
  id: string;
  space: Space;
  host: Host;
  url: string;
  repo: string;
  number: number;
  title: string;
  status: PRStatus;
  target: string;
  reviewed: boolean;
  ended: Instant | null;
  sessions?: SessionLink[];
  related?: RelatedItem[];
}

export interface DevActivity {
  prs: PullRequest[];
  reviews: ReviewRequest[];
  builds: Build[];
  issues: Issue[];
  recent: RecentPR[];
  sources: Sources;
}

export type JobState = 'passed' | 'failed' | 'canceled' | 'skipped' | 'running' | 'queued' | (string & {});

export interface JobStep {
  number: number;
  name: string;
  state: JobState;
  started: Instant | null;
  completed: Instant | null;
}

/** `GET /dev/prs/{id}/checks/{name}`: a GitHub Actions job, its steps and its failed step's log. */
export interface CheckJob {
  check: Check;
  job: {
    id: number;
    name: string;
    state: JobState;
    status: string;
    conclusion: string | null;
    started: Instant | null;
    completed: Instant | null;
    url: string | null;
  };
  steps: JobStep[];
  failed_step: number | null;
  log: { step: number | null; text: string; lines: number; truncated: boolean } | null;
  log_error: string | null;
  fetched: Instant | null;
}

/** One hunk of a file's diff; each line keeps its mark (` `, `+`, `-` or `\`). */
export interface DiffHunk {
  index: number;
  old_start: number;
  old_lines: number;
  new_start: number;
  new_lines: number;
  section: string;
  lines: string[];
}

export interface ChangedFile {
  path: string;
  previous_path: string | null;
  status: string;
  additions: number;
  deletions: number;
  hunks: DiffHunk[];
  /** A binary file, or one GitHub gives no diff for. */
  no_patch: boolean;
  truncated: boolean;
}

/** `GET /dev/prs/{id}/files` (feature `dev_pr_files`): a GitHub PR's files at its head commit. */
export interface PullRequestFiles {
  head: string;
  base: string;
  files: ChangedFile[];
  changed_files: number;
  truncated: boolean;
  fetched: Instant | null;
}

const enc = encodeURIComponent;

// --- Reads ---------------------------------------------------------------------------------

export const DEV_KEY = ['dev'] as const;

export function getDev(client: HubClient): Promise<HubResponse<DevActivity>> {
  return client.send<DevActivity>('/dev');
}

export function devQuery(client: HubClient) {
  return queryOptions({
    queryKey: DEV_KEY,
    queryFn: () => getDev(client),
    staleTime: 30_000,
    refetchInterval: 60_000,
  });
}

/** How often an open GitHub run still going is read again: the hub keeps a read 10 s. */
export const LIVE_RUN_POLL_MS = 15_000;

/** Whether a GitHub run's steps may still change: the hub reads them live until it ended. */
export function runStepsMove(detail: BuildDetail | undefined): boolean {
  if (!detail || detail.build.host !== 'github') return false;
  if (detail.live) return detail.ended !== true;
  return detail.build.status === 'queued' || detail.build.status === 'running';
}

export function buildQuery(client: HubClient, id: string) {
  return queryOptions({
    queryKey: ['dev', 'build', id] as const,
    queryFn: () => client.request<BuildDetail>(`/dev/builds/${enc(id)}`),
    staleTime: 10_000,
    refetchInterval: (query) => (runStepsMove(query.state.data) ? LIVE_RUN_POLL_MS : false),
  });
}

export function checkJobQuery(client: HubClient, prId: string, name: string, state: string) {
  return queryOptions({
    // The check's state is in the key: the job is read again once a rerun changes it.
    queryKey: ['dev', 'check', prId, name, state] as const,
    queryFn: () => client.request<CheckJob>(`/dev/prs/${enc(prId)}/checks/${enc(name)}`),
    staleTime: 20_000,
  });
}

export function prFilesQuery(client: HubClient, prId: string, updated: string) {
  return queryOptions({
    // The PR's `updated` is in the key: a push reads its files again.
    queryKey: ['dev', 'files', prId, updated] as const,
    queryFn: () => client.request<PullRequestFiles>(`/dev/prs/${enc(prId)}/files`),
    staleTime: 60_000,
  });
}

// --- Writes to the sync repo (§7.2) ----------------------------------------------------------

export interface AckBody {
  until?: LocalDay;
  note?: string;
  remind?: { on: string };
}

type PRAnswer = { pr: PullRequest };
type BuildAnswer = { build: Build };
type IssueAnswer = { issue: Issue };

export function markPullRequestRead(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/read`, { method: 'POST', idempotencyKey: key });
}

export function acknowledgePullRequest(client: HubClient, id: string, body: AckBody, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/ack`, { method: 'PUT', body, idempotencyKey: key });
}

export function unacknowledgePullRequest(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/ack`, { method: 'DELETE', idempotencyKey: key });
}

export function acknowledgeRepo(client: HubClient, repo: string, host: Host, key = newIdempotencyKey()) {
  return client.request<{ prs: PullRequest[] }>('/dev/prs/ack-all', {
    method: 'POST',
    body: { repo, host },
    idempotencyKey: key,
  });
}

export function parkPullRequest(client: HubClient, id: string, why: string | null, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/park`, {
    method: 'PUT',
    body: why ? { why } : {},
    idempotencyKey: key,
  });
}

export function unparkPullRequest(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/park`, { method: 'DELETE', idempotencyKey: key });
}

export function stopWatchingPullRequest(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<void>(`/dev/prs/${enc(id)}`, { method: 'DELETE', idempotencyKey: key });
}

export function trackReview(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/reviews/${enc(id)}/track`, { method: 'POST', idempotencyKey: key });
}

export function acknowledgeBuild(client: HubClient, id: string, note: string | null, key = newIdempotencyKey()) {
  return client.request<BuildAnswer>(`/dev/builds/${enc(id)}/ack`, {
    method: 'PUT',
    body: note ? { note } : {},
    idempotencyKey: key,
  });
}

export function unacknowledgeBuild(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<BuildAnswer>(`/dev/builds/${enc(id)}/ack`, { method: 'DELETE', idempotencyKey: key });
}

export function markIssueRead(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<IssueAnswer>(`/dev/issues/${enc(id)}/read`, { method: 'POST', idempotencyKey: key });
}

export function dismissIssue(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<void>(`/dev/issues/${enc(id)}`, { method: 'DELETE', idempotencyKey: key });
}

/** The ids of `POST /dev/news/read`, as the overview's items give them; a kind may be left out. */
export interface NewsReadBody {
  prs?: string[];
  issues?: string[];
  builds?: string[];
}

export interface NewsReadAnswer {
  prs: PullRequest[];
  issues: Issue[];
  builds: Build[];
}

/** The server reads at most this many ids of each kind in one request. */
export const NEWS_READ_LIMIT = 100;

/**
 * "Tout marquer lu": reads the PRs and issues and acks the runs named, in one write. Answers
 * what it read; an unknown id is skipped.
 */
export function markNewsRead(client: HubClient, body: NewsReadBody, key = newIdempotencyKey()) {
  const sent: NewsReadBody = {};
  for (const kind of ['prs', 'issues', 'builds'] as const) {
    const ids = body[kind];
    if (ids && ids.length > 0) sent[kind] = ids;
  }
  return client.request<NewsReadAnswer>('/dev/news/read', { method: 'POST', body: sent, idempotencyKey: key });
}

/** The ids cut into bodies of at most `NEWS_READ_LIMIT` of each kind. */
export function newsReadBatches(ids: { prs: string[]; issues: string[]; builds: string[] }): NewsReadBody[] {
  const count = Math.max(ids.prs.length, ids.issues.length, ids.builds.length);
  const batches: NewsReadBody[] = [];
  for (let start = 0; start < count; start += NEWS_READ_LIMIT) {
    const slice = (list: string[]) => list.slice(start, start + NEWS_READ_LIMIT);
    batches.push({ prs: slice(ids.prs), issues: slice(ids.issues), builds: slice(ids.builds) });
  }
  return batches;
}

/** `repo` is `owner/name`. */
export function dismissIssuesOfRepo(client: HubClient, repo: string, key = newIdempotencyKey()) {
  return client.request<void>('/dev/issues', { method: 'DELETE', query: { repo }, idempotencyKey: key });
}

// --- Host actions (§7.3, GitHub only) -------------------------------------------------------

/** Takes a PR id or a review request id. */
export function approvePullRequest(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/approve`, { method: 'POST', idempotencyKey: key });
}

export function mergePullRequest(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/merge`, { method: 'POST', body: {}, idempotencyKey: key });
}

export function rerunCheck(client: HubClient, id: string, name: string, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/checks/rerun`, {
    method: 'POST',
    body: { name },
    idempotencyKey: key,
  });
}

export function rerunBuild(client: HubClient, id: string, key = newIdempotencyKey(), failedOnly = false) {
  return client.request<BuildAnswer>(`/dev/builds/${enc(id)}/rerun`, {
    method: 'POST',
    // Only the failed jobs: `dev_pr_manage`; the body is left empty for the whole run, as before.
    ...(failedOnly ? { body: { failed_only: true } } : {}),
    idempotencyKey: key,
  });
}

// --- A GitHub PR's conversation and its actions (§7.4, feature `dev_pr_actions`) ------------

export const REACTIONS = ['+1', '-1', 'laugh', 'confused', 'heart', 'hooray', 'rocket', 'eyes'] as const;
export type Reaction = (typeof REACTIONS)[number];

export interface PrComment {
  id: string;
  kind: 'issue' | 'review';
  author: string;
  bot: boolean;
  text: string;
  at: Instant | null;
  url: string | null;
  file: string | null;
  line: number | null;
  start_line: number | null;
  side: 'LEFT' | 'RIGHT' | null;
  reply_to: string | null;
  outdated: boolean;
  reactions: Partial<Record<string, number>>;
}

export interface Conversation {
  head: string;
  state: 'open' | 'closed' | 'merged';
  draft: boolean;
  /** GitHub's auto-merge is on (`dev_auto_merge`); absent on an older server. */
  auto_merge?: boolean;
  /** The PR's title, its description (null: too long or holding a key, edited on GitHub) and the
   * logins asked to review (`dev_pr_manage`); absent on an older server. */
  title?: string;
  description?: string | null;
  reviewers?: string[];
  author: string;
  me: string | null;
  can_act: boolean;
  comments: PrComment[];
  truncated: boolean;
  fetched: Instant | null;
}

export function conversationQuery(client: HubClient, prId: string, updated: string) {
  return queryOptions({
    queryKey: ['dev', 'conversation', prId, updated] as const,
    queryFn: () => client.request<Conversation>(`/dev/prs/${enc(prId)}/conversation`),
    staleTime: 15_000,
  });
}

export interface CommentBody {
  head: string;
  text: string;
  reply_to?: string;
  path?: string;
  line?: number;
  side?: 'LEFT' | 'RIGHT';
}

export function postComment(client: HubClient, id: string, body: CommentBody, key = newIdempotencyKey()) {
  return client.request<{ comment: PrComment | null }>(`/dev/prs/${enc(id)}/comments`, { method: 'POST', body, idempotencyKey: key });
}

export function postReaction(client: HubClient, id: string, head: string, on: string, content: Reaction, key = newIdempotencyKey()) {
  return client.request<{ reaction: { on: string; content: Reaction } }>(`/dev/prs/${enc(id)}/reactions`, {
    method: 'POST',
    body: { head, on, content },
    idempotencyKey: key,
  });
}

export function setDraft(client: HubClient, id: string, head: string, draft: boolean, key = newIdempotencyKey()) {
  return client.request<PRAnswer & { draft: boolean }>(`/dev/prs/${enc(id)}/ready`, {
    method: 'POST',
    body: { head, draft },
    idempotencyKey: key,
  });
}

export function setAutoMerge(client: HubClient, id: string, head: string, enabled: boolean, key = newIdempotencyKey()) {
  return client.request<PRAnswer & { auto_merge: boolean }>(`/dev/prs/${enc(id)}/auto-merge`, {
    method: 'POST',
    body: { head, enabled },
    idempotencyKey: key,
  });
}

/** Ask people to review and stop asking others (`dev_pr_manage`, §7.4). */
export function setReviewers(
  client: HubClient,
  id: string,
  head: string,
  change: { add: string[]; remove: string[] },
  key = newIdempotencyKey(),
) {
  return client.request<PRAnswer & { reviewers: string[] }>(`/dev/prs/${enc(id)}/reviewers`, {
    method: 'POST',
    body: { head, ...change },
    idempotencyKey: key,
  });
}

/** Change the title and the description of an open PR (`dev_pr_manage`, §7.4). */
export function editPullRequest(
  client: HubClient,
  id: string,
  head: string,
  change: { title?: string; description?: string },
  key = newIdempotencyKey(),
) {
  return client.request<PRAnswer & { title: string; description: string | null }>(`/dev/prs/${enc(id)}/edit`, {
    method: 'POST',
    body: { head, ...change },
    idempotencyKey: key,
  });
}

// --- Viewed files, merge queue, stacked PRs, threads resolved after a push (§7.4) -----------

/** The files the user marked viewed on GitHub (`dev_pr_viewed`). */
export interface ViewedFiles {
  head: string;
  viewed: string[];
  truncated: boolean;
}

export function prViewedQuery(client: HubClient, prId: string) {
  return queryOptions({
    queryKey: ['dev', 'viewed', prId] as const,
    queryFn: () => client.request<ViewedFiles>(`/dev/prs/${enc(prId)}/viewed`),
    staleTime: 30_000,
  });
}

export function setFilesViewed(
  client: HubClient,
  id: string,
  head: string,
  paths: string[],
  viewed: boolean,
  key = newIdempotencyKey(),
) {
  return client.request<{ head: string; viewed: string[]; changed: number }>(`/dev/prs/${enc(id)}/viewed`, {
    method: 'POST',
    body: { head, paths, viewed },
    idempotencyKey: key,
  });
}

/** Where the PR is in its base branch's merge queue (`dev_merge_queue`). */
export interface MergeQueueState {
  base: string;
  available: boolean;
  in_queue: boolean;
  position: number | null;
  state: string | null;
}

export function mergeQueueQuery(client: HubClient, prId: string) {
  return queryOptions({
    queryKey: ['dev', 'merge-queue', prId] as const,
    queryFn: () => client.request<MergeQueueState & { head: string }>(`/dev/prs/${enc(prId)}/merge-queue`),
    staleTime: 15_000,
  });
}

export function setMergeQueue(client: HubClient, id: string, head: string, enqueued: boolean, key = newIdempotencyKey()) {
  return client.request<PRAnswer & { merge_queue: MergeQueueState }>(`/dev/prs/${enc(id)}/merge-queue`, {
    method: 'POST',
    body: { head, enqueued },
    idempotencyKey: key,
  });
}

/** What a PR still waits for, which merging it now would skip (`dev_force_merge`). */
export interface UnmetRule {
  code: 'checks_failed' | 'checks_running' | 'changes_requested' | 'review_missing' | 'behind' | 'base_first' | 'rules';
  /** The first checks or people concerned; `count` says how many there are. */
  names: string[];
  count: number;
}

/** Whether GitHub lets this user merge the PR before its branch rules are met. */
export interface ForceMerge {
  head: string;
  base: string;
  available: boolean;
  reason: string | null;
  bypass: boolean;
  unmet: UnmetRule[];
}

export function forceMergeQuery(client: HubClient, prId: string) {
  return queryOptions({
    queryKey: ['dev', 'force-merge', prId] as const,
    queryFn: () => client.request<ForceMerge>(`/dev/prs/${enc(prId)}/force-merge`),
    staleTime: 15_000,
  });
}

/** Merges at the head shown, skipping what the confirmation named and nothing more. */
export function forceMerge(client: HubClient, id: string, shown: ForceMerge, key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/force-merge`, {
    method: 'POST',
    body: { head: shown.head, unmet: shown.unmet.map((rule) => rule.code), confirmed: true },
    idempotencyKey: key,
  });
}

/** A PR of a stack (`dev_pr_stacks`); `id` is set when the hub follows it. */
export interface StackMember {
  number: number;
  title: string;
  state: 'open' | 'merged' | 'closed';
  draft: boolean;
  url: string;
  head: string;
  base: string;
  id: string | null;
  current: boolean;
  parent: number | null;
  depth: number;
}

export interface PrStack {
  stack: StackMember[];
  forks: boolean;
  cycle: boolean;
  truncated: boolean;
  base_gone: boolean;
}

export function prStackQuery(client: HubClient, prId: string, updated: string) {
  return queryOptions({
    queryKey: ['dev', 'stack', prId, updated] as const,
    queryFn: () => client.request<PrStack>(`/dev/prs/${enc(prId)}/stack`),
    staleTime: 30_000,
  });
}

export interface StackOnTop {
  head: string;
  branch: string;
  title: string;
  description?: string;
  draft?: boolean;
}

export function openOnTop(client: HubClient, id: string, body: StackOnTop, key = newIdempotencyKey()) {
  return client.request<{ pull: StackMember }>(`/dev/prs/${enc(id)}/stack`, { method: 'POST', body, idempotencyKey: key });
}

/** A review thread, by its first comment (`dev_thread_resolve`). */
export interface PrThread {
  comment: string;
  resolved: boolean;
  after_push: boolean;
}

export function prThreadsQuery(client: HubClient, prId: string) {
  return queryOptions({
    queryKey: ['dev', 'threads', prId] as const,
    queryFn: () => client.request<{ head: string; threads: PrThread[] }>(`/dev/prs/${enc(prId)}/threads`),
    staleTime: 15_000,
  });
}

export function resolveAfterPush(
  client: HubClient,
  id: string,
  head: string,
  comments: string[],
  enabled: boolean,
  key = newIdempotencyKey(),
) {
  return client.request<{ pending: { comment: string; head: string; added: Instant }[] }>(
    `/dev/prs/${enc(id)}/threads/resolve-after-push`,
    { method: 'POST', body: { head, comments, enabled }, idempotencyKey: key },
  );
}

// --- Deployments waiting for a review (§7.5, feature `dev_deployments`) ---------------------

export interface DeploymentEnvironment {
  id: number;
  name: string;
  url: string | null;
  can_approve: boolean;
  wait_timer: number;
  reviewers: string[];
}

export interface Deployment {
  id: string;
  space: Space;
  url: string;
  owner: string;
  repo: string;
  run: number;
  workflow: string;
  number: number | null;
  branch: string | null;
  commit: string;
  head: string;
  actor: string | null;
  event: string | null;
  created: Instant | null;
  can_approve: boolean;
  environments: DeploymentEnvironment[];
}

/** A run GitHub holds until someone with write access approves it (`dev_run_approvals`): the
 * workflows of an outside contributor's PR. */
export interface HeldRun extends Omit<Deployment, 'environments'> {
  pr: { number: number; title: string; author: string | null; url: string };
}

export interface Deployments {
  deployments: Deployment[];
  /** Absent on an older server. */
  runs?: HeldRun[];
  can_act: boolean;
  repos: number;
  errors: string[];
  fetched: Instant | null;
}

export function deploymentsQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['dev', 'deployments'] as const,
    queryFn: () => client.request<Deployments>('/dev/deployments'),
    staleTime: 30_000,
  });
}

export function reviewDeployment(
  client: HubClient,
  id: string,
  body: { head: string; state: 'approved' | 'rejected'; comment: string; environments?: number[] },
  key = newIdempotencyKey(),
) {
  return client.request<{ state: string; environments: number[] }>(`/dev/deployments/${enc(id)}/review`, {
    method: 'POST',
    body,
    idempotencyKey: key,
  });
}

export function approveRun(client: HubClient, id: string, head: string, key = newIdempotencyKey()) {
  return client.request<{ approved: boolean }>(`/dev/deployments/${enc(id)}/approve-run`, {
    method: 'POST',
    body: { head },
    idempotencyKey: key,
  });
}

export function setPrState(client: HubClient, id: string, head: string, state: 'open' | 'closed', key = newIdempotencyKey()) {
  return client.request<PRAnswer>(`/dev/prs/${enc(id)}/state`, { method: 'POST', body: { head, state }, idempotencyKey: key });
}
