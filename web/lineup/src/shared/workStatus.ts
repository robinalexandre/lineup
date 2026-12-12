/**
 * The one status vocabulary (DESIGN §4.2): five states, drawn by `StatusGlyph` and read with the
 * same words on sessions, remote commands, pull requests, checks, runs, handoffs and Today. Each
 * screen maps its model onto it here, as `WorkStatus.swift` does in HubKit, so the web app and
 * the native apps never disagree on a state.
 */

import type { AttentionItem } from '../api/overview';

export type WorkStatus = 'working' | 'needsYou' | 'done' | 'failed' | 'idle';

export const WORK_STATUSES: readonly WorkStatus[] = ['working', 'needsYou', 'done', 'failed', 'idle'];

/** The groups of a sessions list grouped by status, in their order (DESIGN §6.7). */
export type StatusGroup = 'needsYou' | 'working' | 'idle';

export const STATUS_GROUPS: readonly StatusGroup[] = ['needsYou', 'working', 'idle'];

/** A session that failed waits for the user to pick it up again; one that is done is idle. */
export function groupOf(status: WorkStatus): StatusGroup {
  switch (status) {
    case 'needsYou':
    case 'failed':
      return 'needsYou';
    case 'working':
      return 'working';
    default:
      return 'idle';
  }
}

/** `items` in the groups' order, each keeping its order; empty groups are left out. */
export function groupByStatus<T>(items: readonly T[], status: (item: T) => WorkStatus): { group: StatusGroup; items: T[] }[] {
  const buckets = new Map<StatusGroup, T[]>();
  for (const item of items) {
    const group = groupOf(status(item));
    buckets.set(group, [...(buckets.get(group) ?? []), item]);
  }
  return STATUS_GROUPS.flatMap((group) => {
    const shown = buckets.get(group);
    return shown && shown.length > 0 ? [{ group, items: shown }] : [];
  });
}

/**
 * A session's state as its computer reports it: `silent` is mid-turn and quiet, `cut` a turn a
 * restart interrupted. A prompt waiting for an answer needs the user; a message from the app
 * running is working. A session that reports nothing is done once its PRs are all merged or closed.
 */
export function sessionWorkStatus(
  session: { state?: string | null; pr_state?: string | null; live?: { state?: string | null } | null },
  live: { waitingPrompts?: number; commandRunning?: boolean } = {},
): WorkStatus {
  const reported = terminalLiveStatus(session.live?.state) ?? reportedSessionStatus(session.state, session.pr_state);
  if ((live.waitingPrompts ?? 0) > 0) return 'needsYou';
  if (live.commandRunning && reported !== 'needsYou') return 'working';
  return reported;
}

/**
 * What a terminal session's hooks said last (`live`, `sessions_live_state`): it wins over the
 * computer's older report. Null for no live state, or one this app does not know.
 */
export function terminalLiveStatus(state: string | null | undefined): WorkStatus | null {
  switch (state) {
    case 'working':
      return 'working';
    case 'needs_you':
      return 'needsYou';
    case 'done':
      return 'done';
    case 'failed':
      return 'failed';
    default:
      return null;
  }
}

function reportedSessionStatus(state: string | null | undefined, prState: string | null | undefined): WorkStatus {
  switch (state) {
    case 'running':
    case 'silent':
      return 'working';
    case 'waiting':
      return 'needsYou';
    case 'cut':
      return 'failed';
    default:
      return prState === 'done' ? 'done' : 'idle';
  }
}

/** A message sent to a session from the app (hub-api.md §8.4). */
export function commandWorkStatus(state: string): WorkStatus {
  switch (state) {
    case 'running':
      return 'working';
    case 'done':
      return 'done';
    case 'failed':
      return 'failed';
    default:
      return 'idle';
  }
}

/** A pull request by what it waits for: a red CI is a failure, whatever else it waits for. */
export function prWorkStatus(code: string, ciState?: string | null): WorkStatus {
  switch (code) {
    case 'ci_fix':
      return 'failed';
    case 'conflict_fix':
    case 'ci_requeue':
    case 'changes_from_us':
      return ciState === 'failed' ? 'failed' : 'needsYou';
    case 'ci':
      return 'working';
    case 'merge':
    case 'merged':
    case 'completed':
      return 'done';
    default:
      return 'idle';
  }
}

/** A CI check, an Actions job or step, a pipeline run or step: one table for every "run" state. */
export function runWorkStatus(state: string): WorkStatus {
  switch (state) {
    case 'running':
      return 'working';
    case 'passed':
    case 'succeeded':
    case 'partially succeeded':
    case 'issues':
      return 'done';
    case 'failed':
    case 'broken':
    case 'expired':
      return 'failed';
    default:
      return 'idle';
  }
}

/** A self-running handoff's status (`running`, `needs-you`, `failed`, `done`, queued). */
export function handoffRunWorkStatus(status: string | null | undefined): WorkStatus {
  switch (status) {
    case 'running':
      return 'working';
    case 'needs-you':
      return 'needsYou';
    case 'failed':
      return 'failed';
    case 'done':
      return 'done';
    default:
      return 'idle';
  }
}

/** A row of Today (hub-api.md §5): its tone, sharpened by its reason. */
export function itemWorkStatus(item: Pick<AttentionItem, 'tone' | 'reason' | 'kind'>): WorkStatus {
  // A terminal session waiting there needs the user, whatever its tone (§5.1, `live=1`).
  if (item.kind === 'terminal') return 'needsYou';
  switch (item.reason) {
    case 'run_failed':
    case 'failed':
    case 'ci_fix':
      return 'failed';
    case 'running':
      return 'working';
  }
  switch (item.tone) {
    case 'attention':
      return 'needsYou';
    case 'pending':
      if (item.reason === 'review_requested' || item.reason === 'open_elsewhere') return 'needsYou';
      return item.kind === 'build' ? 'working' : 'idle';
    case 'ok':
      return 'done';
    default:
      return 'idle';
  }
}
