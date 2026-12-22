/** Meals (docs/hub-api.md §9.2): the journal of a day, its writes and the assistant's estimates. */

import { queryOptions } from '@tanstack/react-query';
import type { OutboxRequest } from '../shared/outbox';
import { newIdempotencyKey, type HubClient, type HubResponse } from './client';
import type { Ingredient } from './guides';
import type { Instant, LocalDay } from './types';

export type MealMoment = 'breakfast' | 'lunch' | 'snack' | 'aperitif' | 'dinner';

export interface Estimate {
  protein_g: number;
  kcal: number;
  fat_g?: number | null;
  carbs_g?: number | null;
  comment: string;
  at: Instant | null;
  by?: 'assistant' | 'user';
  failed?: boolean;
}

export interface MealRecipe {
  id: string;
  title: string;
  servings: string;
  portions: number;
  ingredients: Ingredient[];
}

export interface Meal {
  id: string;
  date: LocalDay;
  time: string;
  moment: MealMoment;
  text: string;
  /** `<sha256>.jpg` or "". */
  photo: string;
  estimate: Estimate | null;
  created_at: Instant | null;
  updated_at?: Instant | null;
  tz?: string;
  space: 'perso';
  recipe?: MealRecipe;
}

export interface MealTotals {
  protein_g: number;
  kcal: number;
  fat_g: number;
  carbs_g: number;
  meals: number;
  estimated: number;
}

export interface MealDay extends MealTotals {
  date: LocalDay;
}

export interface AdviceSuggestion {
  text: string;
  recipe: { id: string; title: string } | null;
}

/** The assistant's word on a day: balanced or not, and what to add or change. */
export interface Advice {
  balanced: boolean;
  headline: string;
  /** May be "". */
  summary: string;
  /** 0 to 4. */
  suggestions: AdviceSuggestion[];
  at: Instant;
  /** False once the day's meals changed since it was made. */
  fresh: boolean;
}

export interface AdviceAnswer {
  advice: Advice | null;
  advising: boolean;
}

export interface MealsResponse {
  date: LocalDay;
  meals: Meal[];
  totals: MealTotals;
  estimating: string[];
  /** Absent from a server older than the day's advice. */
  advice?: Advice | null;
  advising?: boolean;
  targets: { protein_g: [number, number]; kcal: [number, number] };
  /** The targets someone set; for the others `targets` holds a general figure. Absent from an older server. */
  targets_set?: string[];
  moments: Record<string, string>;
  days: MealDay[];
}

/** `POST /meals`: a photo or text, at least. `photo` is a `data:image/jpeg;base64,…` URL. */
export interface MealForm {
  date: LocalDay;
  time: string;
  moment: MealMoment;
  text: string;
  /** Create: a data URL or "". Update: absent keeps the photo, null removes it. */
  photo?: string | null;
  tz?: string;
  recipe?: { id: string; portions: number };
}

export interface EstimateForm {
  protein_g: number;
  kcal: number;
  fat_g?: number | null;
  carbs_g?: number | null;
  comment?: string;
}

const mealPath = (id: string) => `/meals/${encodeURIComponent(id)}`;

export function listMeals(client: HubClient, date: LocalDay): Promise<HubResponse<MealsResponse>> {
  return client.send<MealsResponse>('/meals', { query: { date } });
}

export function mealsQuery(client: HubClient, date: LocalDay) {
  return queryOptions({
    queryKey: ['meals', date] as const,
    queryFn: () => listMeals(client, date),
    staleTime: 15_000,
  });
}

/**
 * The writes the outbox may replay: a create with its key; an edit or a correction (the
 * person's own figures, `by: "user"`) sets the values.
 */
export const mealRequests = {
  create: (form: MealForm, key: string): OutboxRequest => ({ method: 'POST', path: '/meals', body: form, idempotencyKey: key }),
  update: (id: string, form: MealForm): OutboxRequest => ({ method: 'PUT', path: mealPath(id), body: form }),
  correct: (id: string, form: EstimateForm): OutboxRequest => ({ method: 'PUT', path: `${mealPath(id)}/estimate`, body: form }),
};

export function createMeal(client: HubClient, form: MealForm, key = newIdempotencyKey()) {
  return client.request<{ meal: Meal }>('/meals', { method: 'POST', body: form, idempotencyKey: key });
}

export function deleteMeal(client: HubClient, id: string) {
  return client.request<void>(mealPath(id), { method: 'DELETE' });
}

/** A new estimate, even over a shown one (`202`); `503 disabled` without automatic estimates. */
export function requestEstimate(client: HubClient, id: string) {
  return client.request<{ meal: Meal; estimating: boolean }>(`${mealPath(id)}/estimate`, { method: 'POST' });
}

/** A new advice on the day (`202`); `409 no_meals` on an empty day, `503 disabled` without estimates. */
export function requestAdvice(client: HubClient, date: LocalDay) {
  return client.request<AdviceAnswer>('/meals/advice', { method: 'POST', query: { date } });
}
