/**
 * One day of the journal and every write on it (the native `MealsStore`): create, edit, the
 * estimate asked again or corrected, and the delete that waits 5 s behind "Annuler". Each
 * write updates the day at once, then reloads it (the totals are the server's) and the
 * overview (Aujourd'hui's meals row). A create, an edit or a correction that cannot reach the
 * hub waits in the outbox, shown in the day.
 */

import { useQuery, useQueryClient, type QueryClient } from '@tanstack/react-query';
import { useCallback, useMemo } from 'react';
import { newIdempotencyKey, type HubResponse } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  deleteMeal,
  mealRequests,
  mealsQuery,
  requestAdvice,
  requestEstimate,
  type AdviceAnswer,
  type EstimateForm,
  type Meal,
  type MealForm,
  type MealsResponse,
} from '../../api/meals';
import type { LocalDay } from '../../api/types';
import { useSession } from '../../auth/session';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useOnline } from '../../shared/hooks';
import { inResponse, sendOrQueue, useOptimistic } from '../../shared/optimistic';
import type { OutboxRequest } from '../../shared/outbox';
import { useStaging } from '../../shared/staging';
import { useToast } from '../../shared/toast';
import { mealsCopy as copy } from './copy';
import { isDayBusy } from './mealsModel';

type Cached = HubResponse<MealsResponse>;

/** While an estimate or an advice is under way, the day is asked again this often. */
export const ESTIMATE_POLL_MS = 4000;

/** Puts the server's answer to `POST /meals/advice` in the day's cache. */
export function putAdvice(queryClient: QueryClient, day: LocalDay, answer: AdviceAnswer): void {
  queryClient.setQueryData<Cached>(['meals', day], (old) =>
    old ? { ...old, data: { ...old.data, advice: answer.advice, advising: answer.advising } } : old,
  );
}

/** Puts a meal in its day's cached list (`null` takes it out), with its estimating flag. */
export function putMeal(queryClient: QueryClient, day: LocalDay, id: string, next: Meal | null, estimating?: boolean): void {
  queryClient.setQueryData<Cached>(['meals', day], (old) => {
    if (!old) return old;
    const meals = old.data.meals.filter((meal) => meal.id !== id);
    let list = old.data.estimating.filter((other) => other !== id);
    if (next && estimating) list = [...list, next.id];
    if (next && estimating === undefined && old.data.estimating.includes(id)) list = [...list, next.id];
    return { ...old, data: { ...old.data, meals: next ? [...meals, next] : meals, estimating: list } };
  });
}

/** A meal as a toast names it: "Déjeuner · 12:40". */
export function mealLabel(meal: Pick<Meal, 'moment' | 'time'>): string {
  return `${copy.moment[meal.moment]} · ${meal.time}`;
}

/** The day's own sentence for a failed write; the shared one for the rest. */
export function mealsErrorMessage(error: unknown): string {
  if (!isHubError(error)) return commonCopy.error.unknown;
  if (error.code === 'disabled') return copy.estimate.disabled;
  if (error.code === 'no_meals') return copy.advice.noMeals;
  return errorMessage(error);
}

export function useMealsDay(day: LocalDay) {
  const { session } = useSession();
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const online = useOnline();
  const query = useQuery({
    ...mealsQuery(hub, day),
    enabled: session !== null,
    refetchInterval: (current) => (isDayBusy(current.state.data?.data) ? ESTIMATE_POLL_MS : false),
  });
  const staging = useStaging<'delete'>();

  const data = query.data?.data;
  const servedOffline = query.data?.offline ?? false;
  const readOnly = !online || servedOffline || isHubError(query.error, 'offline');
  const hidden = useMemo(() => new Set(staging.staged.keys()), [staging.staged]);

  const reload = useCallback(() => {
    void queryClient.invalidateQueries({ queryKey: ['meals'] });
    void queryClient.invalidateQueries({ queryKey: ['overview'] });
  }, [queryClient]);

  const failed = useCallback(
    (error: unknown, retry?: () => void) => {
      if (isHubError(error, 'not_found')) reload();
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${mealsErrorMessage(error)}`,
        action: retry && !isHubError(error, 'not_found') ? { label: commonCopy.retry, onClick: retry } : undefined,
      });
    },
    [toast, reload],
  );

  /**
   * The sheets wait for the hub's answer, so a `422` shows under its field. A write that cannot
   * reach the hub waits in the outbox instead: the sheet closes and the day shows it as it will be.
   */
  const queued = useCallback(
    async (request: OutboxRequest, label: string, shown: () => void): Promise<{ meal: Meal } | null> => {
      const sent = await sendOrQueue<{ meal: Meal }>(request, label, [['meals'], ['overview']]);
      if ('answer' in sent) return sent.answer;
      shown();
      toast.show({ text: commonCopy.state.queued(label) });
      return null;
    },
    [toast],
  );

  const actions = useMemo(
    () => ({
      /** Throws, so the sheet can show a `422` under its field. */
      create: async (form: MealForm, key: string = newIdempotencyKey()) => {
        const provisional: Meal = {
          id: `pending-${key}`,
          date: form.date,
          time: form.time,
          moment: form.moment,
          text: form.text,
          photo: '',
          estimate: null,
          created_at: null,
          space: 'perso',
        };
        const answer = await queued(mealRequests.create(form, key), mealLabel(form), () =>
          putMeal(queryClient, form.date, provisional.id, provisional),
        );
        if (!answer) return provisional;
        putMeal(queryClient, answer.meal.date, answer.meal.id, answer.meal, true);
        reload();
        return answer.meal;
      },
      update: async (meal: Meal, form: MealForm) => {
        const changed = form.text !== meal.text || form.photo !== undefined;
        const answer = await queued(mealRequests.update(meal.id, form), mealLabel(form), () =>
          putMeal(queryClient, meal.date, meal.id, { ...meal, time: form.time, moment: form.moment, text: form.text, photo: form.photo === null ? '' : meal.photo }),
        );
        if (!answer) return meal;
        putMeal(queryClient, meal.date, meal.id, answer.meal, changed ? true : undefined);
        reload();
        return answer.meal;
      },
      correct: async (meal: Meal, form: EstimateForm) => {
        const estimate = { comment: '', ...form, at: null, by: 'user' as const };
        const answer = await queued(mealRequests.correct(meal.id, form), mealLabel(meal), () =>
          putMeal(queryClient, meal.date, meal.id, { ...meal, estimate }, false),
        );
        if (!answer) return meal;
        putMeal(queryClient, meal.date, meal.id, answer.meal, false);
        reload();
        return answer.meal;
      },
      /**
       * Shows "estimating" at once and puts it back when the hub refuses (DESIGN §4.5). Not
       * queued: each try asks the model again, so it is never replayed unseen.
       */
      reestimate: async (meal: Meal) => {
        const estimating = (data: MealsResponse, on: boolean) => ({
          ...data,
          estimating: on ? [...data.estimating.filter((id) => id !== meal.id), meal.id] : data.estimating.filter((id) => id !== meal.id),
        });
        const was = data?.estimating.includes(meal.id) ?? false;
        await optimistic(
          mealLabel(meal),
          {
            key: ['meals', meal.date],
            apply: inResponse((list: MealsResponse) => estimating(list, true)),
            send: () => requestEstimate(hub, meal.id),
            settle: inResponse((list: MealsResponse, answer: { meal: Meal; estimating: boolean }) => ({
              ...estimating(list, answer.estimating),
              meals: list.meals.map((m) => (m.id === meal.id ? answer.meal : m)),
            })),
            rollback: inResponse((list: MealsResponse) => estimating(list, was)),
            invalidate: [['overview']],
          },
          { reason: mealsErrorMessage },
        );
      },
      advise: async () => {
        try {
          putAdvice(queryClient, day, await requestAdvice(hub, day));
          reload();
        } catch (error) {
          if (isHubError(error, 'no_meals')) reload();
          failed(error, isHubError(error, 'disabled') || isHubError(error, 'no_meals') ? undefined : () => void actions.advise());
        }
      },
      /** The card leaves at once; the DELETE goes once "Annuler" is gone. */
      delete: (meal: Meal) => {
        const send = async () => {
          try {
            await deleteMeal(hub, meal.id);
            putMeal(queryClient, meal.date, meal.id, null);
            staging.release(meal.id);
            reload();
          } catch (error) {
            staging.release(meal.id);
            failed(error, () => {
              staging.hold(meal.id, 'delete');
              void send();
            });
          }
        };
        staging.stage(meal.id, 'delete', () => void send());
        toast.show({ text: copy.toast.deleted, action: { label: copy.toast.undo, onClick: () => staging.undo(meal.id) } });
      },
      undoLast: () => staging.undoLast(),
    }),
    [day, data, queryClient, reload, failed, staging, toast, queued, optimistic],
  );

  return { query, data, hidden, readOnly, actions };
}
