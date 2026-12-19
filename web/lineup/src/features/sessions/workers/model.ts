/** The sessions list with its workers under their coordinator, and a worker's state in words. */

import type { SessionSummary } from '../../../api/overview';
import type { SessionWorker } from '../../../api/sessionWorkers';
import type { WorkStatus } from '../../../shared/workStatus';
import { workersCopy } from './copy';

export interface NestedSessions {
  /** The sessions shown at their own place. */
  roots: SessionSummary[];
  /** The workers shown under a root, those a worker started right after it, with their level. */
  under: ReadonlyMap<string, { session: SessionSummary; level: number }[]>;
}

/**
 * A worker goes under its coordinator when that one is in the list on the same computer; it keeps
 * its own place otherwise (another page, pinned, archived, or a hub that says no link).
 */
export function nestWorkers(sessions: readonly SessionSummary[]): NestedSessions {
  const known = new Map(sessions.map((session) => [session.id, session]));
  const parentOf = (session: SessionSummary) => {
    const id = session.worker_of?.id;
    return id && id !== session.id && known.get(id)?.machine === session.machine ? id : null;
  };
  const children = new Map<string, SessionSummary[]>();
  for (const session of sessions) {
    const parent = parentOf(session);
    if (parent) children.set(parent, [...(children.get(parent) ?? []), session]);
  }
  const roots = sessions.filter((session) => !parentOf(session));
  const under = new Map<string, { session: SessionSummary; level: number }[]>();
  for (const root of roots) {
    const rows: { session: SessionSummary; level: number }[] = [];
    const walk = (id: string, level: number) => {
      for (const session of children.get(id) ?? []) {
        rows.push({ session, level });
        walk(session.id, level + 1);
      }
    };
    walk(root.id, 1);
    if (rows.length > 0) under.set(root.id, rows);
  }
  return { roots, under };
}

const STATUS: Record<string, WorkStatus> = {
  running: 'working',
  asking: 'working',
  done: 'done',
  blocked: 'failed',
  silent: 'failed',
};

export function workerStatus(worker: Pick<SessionWorker, 'state'>): WorkStatus {
  return STATUS[worker.state] ?? 'idle';
}

export function isAtWork(worker: Pick<SessionWorker, 'state'>): boolean {
  return worker.state === 'running' || worker.state === 'asking';
}

export function workerLine(worker: SessionWorker): string {
  if (worker.state === 'running' && worker.run === 'queued') return workersCopy.queued;
  if (worker.state === 'silent' || worker.state === 'stopped') {
    const why = worker.ended ? workersCopy.ended[worker.ended] : undefined;
    if (why) return why;
  }
  return workersCopy.state[worker.state] ?? workersCopy.state.running!;
}
