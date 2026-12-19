/**
 * The remote reads, polled while they are shown (no push yet, docs/hub-api.md §8.4), and the
 * one step a trusted write may need: a passkey check in this browser, then the same call again.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import {
  getActivity,
  getIssueTemplates,
  type IssueTemplates,
  getQuickCommands,
  getRemote,
  getRace,
  getRights,
  listCommands,
  listPrompts,
  listRaces,
  type ActivityItem,
  type QuickCommands,
  type Race,
  type RemoteStatus,
} from '../../../api/sessionsRemote';
import { passkeysSupported, unlockWithPasskey } from '../../../auth/passkey';
import type { SessionSummary } from '../../../api/overview';
import { offers } from '../../../shared/assistant';
import { sessionWorkStatus, type WorkStatus } from '../../../shared/workStatus';
import { isActive, mergeActivity } from './model';

export const REMOTE_KEY = ['sessions', 'remote'] as const;
export const STATUS_KEY = [...REMOTE_KEY, 'status'] as const;
export const PROMPTS_KEY = [...REMOTE_KEY, 'prompts'] as const;
export const COMMANDS_KEY = [...REMOTE_KEY, 'commands'] as const;

const ACTIVE_POLL_MS = 4_000;
const IDLE_POLL_MS = 30_000;

/** Whether this hub says it has the feature; a 404 on its routes hides it too. */
export function remoteOffered(): boolean {
  return offers('sessions') && offers('sessions_remote');
}

/** Whether this hub takes `!` commands from the composer (`sessions_shell`). */
export function shellOffered(): boolean {
  return remoteOffered() && offers('sessions_shell');
}

/** Whether this hub opens an interactive terminal in a session's folder (`sessions_terminal`, §8.22). */
export function terminalOffered(): boolean {
  return remoteOffered() && offers('sessions_terminal');
}

/** Whether this hub lets the queue be edited, a failed message be retried and a task be stopped (`sessions_queue`, §8.17). */
export function queueOffered(): boolean {
  return remoteOffered() && offers('sessions_queue');
}

/** Whether this hub lets a message close the terminal its session is open in (`sessions_take_over`, §8.17). */
export function takeOverOffered(): boolean {
  return remoteOffered() && offers('sessions_take_over');
}

/** Whether this hub says which coding agent each session is, and starts other agents (`sessions_agents`). */
export function agentsOffered(): boolean {
  return offers('sessions') && offers('sessions_agents');
}

/** Whether this hub keeps quick commands for the `!` mode (`sessions_quick_commands`). */
export function quickCommandsOffered(): boolean {
  return shellOffered() && offers('sessions_quick_commands');
}

/** Whether this hub races one prompt across several runs (`sessions_race`, §8.10). */
export function raceOffered(): boolean {
  return remoteOffered() && offers('sessions_race');
}

export const RACES_KEY = [...REMOTE_KEY, 'races'] as const;

const raceActive = (race: Race | null | undefined): boolean =>
  (race?.runs ?? []).some((run) => run.state === 'queued' || run.state === 'running');

/** The recent races, or null on a hub without the route. */
export function useRaces(enabled = true) {
  return useQuery<Race[] | null>({
    queryKey: RACES_KEY,
    enabled: enabled && raceOffered(),
    staleTime: 15_000,
    refetchInterval: (query) => ((query.state.data ?? []).some(raceActive) ? ACTIVE_POLL_MS : IDLE_POLL_MS),
    queryFn: async ({ signal }): Promise<Race[] | null> => {
      try {
        return await listRaces(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

/** One race read whole, polled every few seconds while a run waits or runs. */
export function useRace(id: string) {
  return useQuery<Race>({
    queryKey: [...RACES_KEY, id],
    queryFn: ({ signal }) => getRace(hub, id, signal),
    refetchInterval: (query) => (raceActive(query.state.data) ? ACTIVE_POLL_MS : IDLE_POLL_MS),
  });
}

export const QUICK_KEY = [...REMOTE_KEY, 'quick-commands'] as const;

/** Whether this hub starts sessions from an issue or a pull request, on a base (`sessions_from_issue`). */
export function fromIssueOffered(): boolean {
  return remoteOffered() && offers('sessions_from_issue');
}

export const TEMPLATES_KEY = [...REMOTE_KEY, 'issue-templates'] as const;

/** Each repo's prompt template for issue starts, or null on a hub without the route. */
export function useIssueTemplates() {
  return useQuery({
    queryKey: TEMPLATES_KEY,
    enabled: fromIssueOffered(),
    staleTime: 60_000,
    queryFn: async ({ signal }): Promise<IssueTemplates | null> => {
      try {
        return await getIssueTemplates(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

/** Every repo's quick commands, or null on a hub without the route. */
export function useQuickCommands(enabled: boolean) {
  return useQuery({
    queryKey: QUICK_KEY,
    enabled: enabled && quickCommandsOffered(),
    staleTime: 60_000,
    queryFn: async ({ signal }): Promise<QuickCommands | null> => {
      try {
        return await getQuickCommands(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

/** Every computer's switches, or null on a hub without the feature. */
export function useRemoteStatus(poll = false) {
  const offered = remoteOffered();
  return useQuery({
    queryKey: STATUS_KEY,
    enabled: offered,
    staleTime: 15_000,
    refetchInterval: poll ? IDLE_POLL_MS : false,
    queryFn: async ({ signal }): Promise<RemoteStatus | null> => {
      try {
        return await getRemote(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

export function useSessionCommands(sessionId: string, enabled: boolean) {
  return useQuery({
    queryKey: [...COMMANDS_KEY, sessionId],
    enabled,
    queryFn: ({ signal }) => listCommands(hub, { session_id: sessionId, limit: 20 }, signal),
    refetchInterval: (query) => ((query.state.data ?? []).some(isActive) ? ACTIVE_POLL_MS : IDLE_POLL_MS),
  });
}

export function useSessionPrompts(sessionId: string, enabled: boolean, running: boolean) {
  return useQuery({
    queryKey: [...PROMPTS_KEY, sessionId],
    enabled,
    queryFn: ({ signal }) => listPrompts(hub, { state: 'pending', session_id: sessionId }, signal),
    refetchInterval: running ? ACTIVE_POLL_MS : IDLE_POLL_MS,
  });
}

/** Every pending prompt, for the badge on Sessions. */
export function usePendingPrompts() {
  const status = useRemoteStatus();
  return useQuery({
    queryKey: [...PROMPTS_KEY, 'all'],
    enabled: remoteOffered() && Boolean(status.data),
    queryFn: ({ signal }) => listPrompts(hub, { state: 'pending' }, signal),
    refetchInterval: IDLE_POLL_MS,
    staleTime: 10_000,
  });
}

/** A session's state in the shared vocabulary (DESIGN §4.2), with the prompts it waits on. */
export function useSessionWorkStatus(session: SessionSummary): WorkStatus {
  const prompts = usePendingPrompts();
  const waiting = (prompts.data ?? []).filter((prompt) => prompt.session_id === session.id && prompt.state === 'pending').length;
  return sessionWorkStatus(session, { waitingPrompts: waiting });
}

export function useRights(sessionId: string) {
  return useQuery({
    queryKey: [...REMOTE_KEY, 'rights', sessionId],
    queryFn: ({ signal }) => getRights(hub, sessionId, signal),
    staleTime: 30_000,
  });
}

const LONG_POLL_S = 25;
const RETRY_MS = 5_000;
/** At most one read this often, so a hub answering at once never spins the loop. */
const MIN_GAP_MS = 1_000;

export interface LiveActivity {
  /** Null until the first answer; false on a hub without the route (`404`). */
  supported: boolean | null;
  active: boolean;
  items: ActivityItem[];
}

function pause(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    const timer = setTimeout(resolve, ms);
    signal.addEventListener('abort', () => {
      clearTimeout(timer);
      resolve();
    });
  });
}

/**
 * A session's live activity, long-polled while its screen is shown and stopped when it
 * leaves. A turn's end calls `onTurnEnd` (the transcript reads its tail again).
 */
export function useLiveActivity(sessionId: string, enabled: boolean, onTurnEnd?: () => void): LiveActivity {
  const [state, setState] = useState<LiveActivity>({ supported: null, active: false, items: [] });
  const turnEnd = useRef(onTurnEnd);
  turnEnd.current = onTurnEnd;

  useEffect(() => {
    if (!enabled) return;
    const controller = new AbortController();
    const { signal } = controller;
    setState({ supported: null, active: false, items: [] });
    const run = async () => {
      let after = 0;
      let first = true;
      let items: ActivityItem[] = [];
      while (!signal.aborted) {
        const started = Date.now();
        try {
          const page = await getActivity(hub, { session_id: sessionId, after, wait: first ? 0 : LONG_POLL_S }, signal);
          if (signal.aborted) return;
          const ended = !first && page.items.some((item) => item.kind === 'turn_end');
          first = false;
          after = Math.max(after, page.last);
          items = mergeActivity(items, page.items);
          setState({ supported: true, active: page.active, items });
          if (ended) turnEnd.current?.();
          await pause(Math.max(0, MIN_GAP_MS - (Date.now() - started)), signal);
        } catch (error) {
          if (signal.aborted) return;
          if (isHubError(error, 'not_found')) {
            setState({ supported: false, active: false, items: [] });
            return;
          }
          await pause(RETRY_MS, signal);
        }
      }
    };
    void run();
    return () => controller.abort();
  }, [sessionId, enabled]);

  return state;
}

/**
 * Runs a write that needs a trusted app; a browser asked for its passkey check (`403
 * passkey_required`) does it, then runs the write once more with the step-up token.
 */
export async function trusted<T>(run: () => Promise<T>): Promise<T> {
  try {
    return await run();
  } catch (error) {
    if (!isHubError(error, 'passkey_required') || !passkeysSupported()) throw error;
    await unlockWithPasskey(hub);
    return run();
  }
}
