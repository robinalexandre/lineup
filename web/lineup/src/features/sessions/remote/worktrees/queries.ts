import { useQuery } from '@tanstack/react-query';
import { isHubError } from '../../../../api/errors';
import { hub } from '../../../../api/hub';
import { getWorktrees, type ManagedWorktrees } from '../../../../api/sessionsWorktrees';
import { offers } from '../../../../shared/assistant';

export const WORKTREES_KEY = ['sessions', 'remote', 'worktrees'] as const;

const ACTIVE_POLL_MS = 3_000;

/** Whether this hub lists and removes a computer's worktrees (`sessions_worktrees`, §8.13). */
export function worktreesOffered(): boolean {
  return offers('sessions') && offers('sessions_remote') && offers('sessions_worktrees');
}

const waiting = (data: ManagedWorktrees | null | undefined): boolean =>
  (data?.requests ?? []).some((request) => request.state === 'queued' || request.state === 'sent');

/** One computer's worktrees as its runner last listed them, polled while a request waits. */
export function useManagedWorktrees(machine: string, enabled: boolean) {
  return useQuery<ManagedWorktrees | null>({
    queryKey: [...WORKTREES_KEY, machine],
    enabled: enabled && worktreesOffered(),
    staleTime: 10_000,
    refetchInterval: (query) => (waiting(query.state.data) ? ACTIVE_POLL_MS : false),
    queryFn: async ({ signal }) => {
      try {
        return await getWorktrees(hub, machine, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}
