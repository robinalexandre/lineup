/** Whether a session's messages offer "Rewind to here" and "Fork from here", and why not when they cannot. */

import { offersRewind } from '../../../api/sessionRewind';
import { serverCode } from '../../../api/sessionFeedback';
import type { SessionSummary } from '../../../api/overview';
import { agentName, agentSupports, sessionAgent } from '../remote/model';
import { agentsOffered, remoteOffered, useRemoteStatus } from '../remote/queries';
import { rewindCopy } from './copy';

export interface RewindAccess {
  /** The actions work; otherwise they are shown off, with `why`. */
  enabled: boolean;
  why: string | null;
}

/** Null where the actions are not shown at all: an older hub, no remote, a computer not offered. */
export function useRewindAccess(session: SessionSummary | undefined, inAgent: boolean): RewindAccess | null {
  const status = useRemoteStatus();
  if (inAgent || !session || !offersRewind() || !remoteOffered()) return null;
  const machine = status.data?.machines.find((m) => m.machine === session.machine);
  if (!machine) return null;
  const agent = sessionAgent(session.agent, agentsOffered());
  if (agentSupports(machine, agent).rewind === true) return { enabled: true, why: null };
  return {
    enabled: false,
    why: agent === 'claude' ? rewindCopy.unsupportedRunner : rewindCopy.unsupportedAgent(agentName(agent)),
  };
}

/** The sentence for a refusal of the hub, by its code. */
export function rewindError(error: unknown): string {
  const code = serverCode(error);
  const known = rewindCopy.errors as Record<string, string>;
  return (code && known[code]) || rewindCopy.errors.unknown;
}
