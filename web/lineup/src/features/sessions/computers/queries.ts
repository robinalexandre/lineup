/** The computers' status, read while Sessions is shown; empty on a hub without the feature. */

import { useQuery } from '@tanstack/react-query';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { getComputers, type ComputerStatus } from '../../../api/sessions';
import { offers } from '../../../shared/assistant';

export const COMPUTERS_KEY = ['sessions', 'computers'] as const;
const POLL_MS = 60_000;

export function computersOffered(): boolean {
  return offers('sessions') && offers('computers_status');
}

export function useComputers() {
  const offered = computersOffered();
  return useQuery({
    queryKey: COMPUTERS_KEY,
    enabled: offered,
    staleTime: 30_000,
    refetchInterval: POLL_MS,
    retry: 1,
    queryFn: async ({ signal }): Promise<ComputerStatus[] | null> => {
      try {
        return (await getComputers(hub, signal)).computers;
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}
