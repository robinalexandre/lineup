/**
 * The reminders as Rappels shows them, and every action on them with its toast (the native
 * `RemindersStore` and `ReminderActions`): done, delete and snooze wait 5 s behind
 * "Annuler"; stop and restore are sent at once; the space move shows at once and waits in the
 * outbox when the hub cannot be reached.
 */

import { useQuery, useQueryClient, type QueryClient } from '@tanstack/react-query';
import { useCallback, useMemo } from 'react';
import type { HubResponse } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  deleteReminder,
  markReminderDone,
  remindersQuery,
  reminderRequests,
  restoreReminder,
  snoozeReminder,
  type Reminder,
  type RemindersResponse,
} from '../../api/reminders';
import { useSession } from '../../auth/session';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useOnline } from '../../shared/hooks';
import { notesErrorMessage } from '../../shared/notesErrors';
import { inResponse, useOptimistic } from '../../shared/optimistic';
import { useStaging } from '../../shared/staging';
import { useToast } from '../../shared/toast';
import { remindersCopy as copy } from './copy';
import {
  applyWrite,
  draftForm,
  draftFrom,
  momentValue,
  ReminderText,
  type Moment,
  type ReminderWrite,
} from './remindersModel';

type Cached = HubResponse<RemindersResponse>;

/** `next` replaces the note `id` (a move may rename it). */
export function swapReminder(list: RemindersResponse, id: string, next: Reminder | null): RemindersResponse {
  const others = list.reminders.filter((r) => r.id !== id && r.id !== next?.id);
  return { ...list, reminders: next ? [...others, next] : others };
}

/** Puts the server's answer in the list. */
export function putReminder(queryClient: QueryClient, id: string, next: Reminder | null): void {
  queryClient.setQueryData<Cached>(['reminders'], (old) => (old ? { ...old, data: swapReminder(old.data, id, next) } : old));
  void queryClient.invalidateQueries({ queryKey: ['overview'] });
}

export function useReminders() {
  const { session } = useSession();
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const online = useOnline();
  const query = useQuery({ ...remindersQuery(hub), enabled: session !== null });
  const staging = useStaging<ReminderWrite>();
  const { staged } = staging;

  const data = query.data?.data;
  const reminders = useMemo(() => {
    const now = new Date();
    return (data?.reminders ?? []).flatMap((reminder) => {
      const write = staged.get(reminder.id);
      if (!write) return [reminder];
      const shown = applyWrite(reminder, write, now);
      return shown ? [shown] : [];
    });
  }, [data, staged]);

  const servedOffline = query.data?.offline ?? false;
  const upstreamDown = isHubError(query.error, 'upstream');
  /** Offline or with the config repo down, nothing is written (DESIGN §10). */
  const readOnly = !online || servedOffline || upstreamDown;

  const failed = useCallback(
    (error: unknown, retry: () => void) => {
      if (!isHubError(error)) throw error;
      if (error.code === 'changed_elsewhere') {
        // The same body would be refused again: the list shows the latest version instead.
        toast.show({ text: errorMessage(error) });
        void query.refetch();
        return;
      }
      if (error.code === 'not_found') void query.refetch();
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${notesErrorMessage(error, query.dataUpdatedAt)}`,
        action: error.code === 'not_found' ? undefined : { label: commonCopy.retry, onClick: retry },
      });
    },
    [toast, query],
  );

  const send = useCallback(
    async (reminder: Reminder, write: ReminderWrite): Promise<boolean> => {
      try {
        switch (write.kind) {
          case 'done':
            putReminder(queryClient, reminder.id, (await markReminderDone(hub, reminder.id, write.stop)).reminder);
            break;
          case 'snooze':
            putReminder(queryClient, reminder.id, (await snoozeReminder(hub, reminder.id, write.on)).reminder);
            break;
          case 'restore':
            putReminder(queryClient, reminder.id, (await restoreReminder(hub, reminder.id)).reminder);
            break;
          case 'delete':
            await deleteReminder(hub, reminder.id, reminder.rev);
            putReminder(queryClient, reminder.id, null);
            break;
        }
        staging.release(reminder.id);
        return true;
      } catch (error) {
        staging.release(reminder.id);
        failed(error, () => {
          staging.hold(reminder.id, write);
          void send(reminder, write);
        });
        return false;
      }
    },
    [queryClient, staging, failed],
  );

  const staged5s = useCallback(
    (reminder: Reminder, write: ReminderWrite, text: string) => {
      staging.stage(reminder.id, write, () => void send(reminder, write));
      toast.show({
        text,
        action: { label: copy.toast.undo, onClick: () => staging.undo(reminder.id) },
      });
    },
    [staging, send, toast],
  );

  const immediate = useCallback(
    async (reminder: Reminder, write: ReminderWrite, text: string) => {
      staging.hold(reminder.id, write);
      if (await send(reminder, write)) toast.show({ text });
    },
    [staging, send, toast],
  );

  const actions = useMemo(
    () => ({
      /** "Marquer comme fait" or "Fait pour aujourd’hui": the row leaves with the undo toast. */
      complete: (reminder: Reminder) => staged5s(reminder, { kind: 'done', stop: false }, copy.toast.done),
      delete: (reminder: Reminder) => staged5s(reminder, { kind: 'delete' }, copy.toast.deleted),
      snooze: (reminder: Reminder, target: Moment) =>
        staged5s(
          reminder,
          { kind: 'snooze', on: momentValue(target) },
          copy.toast.snoozed(new ReminderText(new Date()).moment(target)),
        ),
      /** After "Arrêter ce rappel pour de bon ?": sent at once, restorable from Terminés. */
      stop: (reminder: Reminder) => void immediate(reminder, { kind: 'done', stop: true }, copy.toast.stopped),
      restore: (reminder: Reminder) => void immediate(reminder, { kind: 'restore' }, copy.toast.restored),
      /**
       * "Déplacer vers Pro / Perso", on top of the cached `rev`: shown at once, queued when the
       * hub cannot be reached, put back when it refuses.
       */
      move: async (reminder: Reminder) => {
        const space = reminder.space === 'pro' ? 'perso' : 'pro';
        const form = { ...draftForm(draftFrom(reminder, new ReminderText(new Date()).today)), space } as const;
        const result = await optimistic(
          reminder.title,
          {
            key: ['reminders'],
            apply: inResponse((list: RemindersResponse) => swapReminder(list, reminder.id, { ...reminder, space })),
            queue: { request: reminderRequests.update(reminder.id, form, reminder.rev) },
            settle: inResponse((list: RemindersResponse, answer: { reminder: Reminder }) => swapReminder(list, reminder.id, answer.reminder)),
            rollback: inResponse((list: RemindersResponse) => swapReminder(list, reminder.id, reminder)),
            invalidate: [['overview']],
          },
          { reason: (error) => (isHubError(error) ? notesErrorMessage(error, query.dataUpdatedAt) : commonCopy.error.unknown) },
        );
        if (result.ok && !result.queued) toast.show({ text: space === 'pro' ? copy.toast.movedToPro : copy.toast.movedToPerso });
        else if (!result.ok && isHubError(result.error) && ['changed_elsewhere', 'not_found'].includes(result.error.code)) void query.refetch();
      },
      undoLast: () => staging.undoLast(),
    }),
    [staged5s, immediate, optimistic, toast, query, staging],
  );

  return { query, data, reminders, readOnly, actions, staged };
}
