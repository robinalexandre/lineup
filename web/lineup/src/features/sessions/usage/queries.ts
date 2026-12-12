/** The plan's usage, read while Sessions is shown; null on a hub without the feature. */

import { useQuery } from '@tanstack/react-query';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { getPlanUsage, type PlanUsage } from '../../../api/sessions';
import { offers } from '../../../shared/assistant';
import { planState } from './model';

export const USAGE_KEY = ['sessions', 'usage'] as const;
const POLL_MS = 60_000;

export function usageOffered(): boolean {
  return offers('sessions') && offers('sessions_usage');
}

export function usePlanUsage() {
  const offered = usageOffered();
  return useQuery({
    queryKey: USAGE_KEY,
    enabled: offered,
    staleTime: 30_000,
    refetchInterval: POLL_MS,
    retry: 1,
    queryFn: async ({ signal }): Promise<PlanUsage | null> => {
      try {
        return await getPlanUsage(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

/** The plan window closest to its limit now ('five_hour', 'seven_day'), or null when none runs. */
export function useTightestWindow(): string | null {
  const { data } = usePlanUsage();
  const state = planState(data, new Date());
  return state.kind === 'windows' ? (state.windows[0]?.kind ?? null) : null;
}
