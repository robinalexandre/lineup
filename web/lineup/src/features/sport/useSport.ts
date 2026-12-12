/**
 * Sport's data: the programmes, the recent logs, a week of logs, and the writes on logs with
 * their toasts (the native `LogsStore` and `SportLogActions`). A delete waits 5 s behind
 * "Annuler"; adding and editing are sent at once.
 */

import { useQuery, useQueryClient, type QueryClient } from '@tanstack/react-query';
import { useCallback, useMemo } from 'react';
import { deleteLog, guidesQuery, logsQuery, type Log } from '../../api/guides';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { useSession } from '../../auth/session';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useStaging } from '../../shared/staging';
import { useToast } from '../../shared/toast';
import { sportCopy as copy } from './copy';
import { addDays, localDay, weekStart } from './model';

/** The log ranges `GET /logs` allows: 62 days at most. */
export const RECENT_DAYS = 61;

export function todayKey(): string {
  return localDay(new Date());
}

export function useWorkouts() {
  const { session } = useSession();
  const query = useQuery({ ...guidesQuery(hub), enabled: session !== null });
  const workouts = useMemo(() => (query.data?.data.guides ?? []).filter((guide) => guide.kind === 'workout'), [query.data]);
  return { query, workouts: query.data ? workouts : null, offline: query.data?.offline ?? false };
}

/** The last two months of logs: the latest of each programme, this week's count, the weeks. */
export function useRecentLogs() {
  const { session } = useSession();
  const today = todayKey();
  return useQuery({ ...logsQuery(hub, addDays(today, -RECENT_DAYS), today), enabled: session !== null });
}

export function useWeekLogs(day: string) {
  const { session } = useSession();
  const start = weekStart(day);
  return useQuery({ ...logsQuery(hub, start, addDays(start, 6)), enabled: session !== null });
}

/** After a write: every list of logs, the programmes' last logs and Aujourd'hui read again. */
/** What a session logged changes. */
export const LOG_QUERIES = ['logs', 'guide', 'log', 'exercise-history', 'overview'] as const;

export function refreshLogs(queryClient: QueryClient): void {
  for (const key of LOG_QUERIES) {
    void queryClient.invalidateQueries({ queryKey: [key] });
  }
}

export function useLogDeletes() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const staging = useStaging<'delete'>();

  const send = useCallback(
    async (log: Log) => {
      try {
        await deleteLog(hub, log.id);
        refreshLogs(queryClient);
      } catch (error) {
        if (isHubError(error, 'not_found')) {
          refreshLogs(queryClient);
        } else {
          toast.show({
            text: `${commonCopy.state.sendFailed} · ${isHubError(error) ? errorMessage(error) : commonCopy.error.unknown}`,
            action: { label: commonCopy.retry, onClick: () => void send(log) },
          });
        }
      } finally {
        staging.release(log.id);
      }
    },
    [queryClient, toast, staging],
  );

  const remove = useCallback(
    (log: Log) => {
      staging.stage(log.id, 'delete', () => {
        staging.hold(log.id, 'delete');
        void send(log);
      });
      toast.show({ text: copy.toast.deleted, action: { label: copy.toast.undo, onClick: () => staging.undo(log.id) } });
    },
    [staging, send, toast],
  );

  const visible = useCallback((logs: Log[]) => logs.filter((log) => !staging.staged.has(log.id)), [staging.staged]);

  return { remove, visible, undoLast: staging.undoLast };
}
