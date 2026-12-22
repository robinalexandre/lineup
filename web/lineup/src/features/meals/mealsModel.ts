/**
 * What the journal shows, as pure functions (the native `MealsDayContent`, `MealsCopy`,
 * `Moment+Windows`, `Gauge`): local days, moments, estimate states, totals, the strip.
 */

import type { Advice, Meal, MealDay, MealMoment, MealsResponse, MealTotals } from '../../api/meals';
import type { LocalDay } from '../../api/types';
import type { IconName } from '../../design/Icon';
import { number } from '../../shared/format';
import { language, locale } from '../../shared/i18n';
import { mealsCopy as copy } from './copy';

// --- Days ----------------------------------------------------------------------------------

const pad = (n: number) => String(n).padStart(2, '0');

/** The browser's local day, `YYYY-MM-DD`. */
export function localDay(date: Date): LocalDay {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** "HH:MM" in the browser's zone. */
export function localTime(date: Date): string {
  return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function isLocalDay(text: string | null | undefined): text is LocalDay {
  if (!text || !/^\d{4}-\d{2}-\d{2}$/.test(text)) return false;
  const date = dateOf(text);
  return localDay(date) === text;
}

/** Noon of a local day, so adding days never trips over a DST change. */
export function dateOf(day: LocalDay): Date {
  const [y, m, d] = day.split('-').map(Number);
  return new Date(y!, m! - 1, d!, 12);
}

export function addDays(day: LocalDay, days: number): LocalDay {
  const date = dateOf(day);
  date.setDate(date.getDate() + days);
  return localDay(date);
}

const capitalised = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

/** "Jeudi 26 novembre", the date under the chevrons. */
export function fullDate(day: LocalDay): string {
  return capitalised(new Intl.DateTimeFormat(locale(), { weekday: 'long', day: 'numeric', month: 'long' }).format(dateOf(day)));
}

/** "Aujourd’hui", "Hier", else "Mardi 24 novembre" (HubCore `Formatters.dayTitle`). */
export function dayTitle(day: LocalDay, today: LocalDay): string {
  if (day === today) return copy.day.today;
  if (day === addDays(today, -1)) return copy.day.yesterday;
  return fullDate(day);
}

/** "mar. 24 nov." (HubCore `Formatters.shortDay`, with the month). */
export function shortDay(day: LocalDay): string {
  return new Intl.DateTimeFormat(locale(), { weekday: 'short', day: 'numeric', month: 'short' }).format(dateOf(day));
}

export function sheetTitle(day: LocalDay, today: LocalDay, editing: boolean): string {
  if (editing) return copy.sheet.titleEdit;
  return day === today ? copy.sheet.titleNew : copy.sheet.titleDay(shortDay(day));
}

// --- Moments -------------------------------------------------------------------------------

export const MOMENTS: MealMoment[] = ['breakfast', 'lunch', 'snack', 'aperitif', 'dinner'];

export const MOMENT_ICON: Record<MealMoment, IconName> = {
  breakfast: 'cup',
  lunch: 'meals',
  snack: 'carrot',
  aperitif: 'wine',
  dinner: 'moon',
};

export function momentLabel(moment: string): string {
  return (copy.moment as Record<string, string>)[moment] ?? copy.moment.snack;
}

export function momentIcon(moment: string): IconName {
  return MOMENT_ICON[moment as MealMoment] ?? MOMENT_ICON.snack;
}

/** The meal windows, start included, end excluded, in minutes since midnight. */
const WINDOWS: [MealMoment, number, number][] = [
  ['breakfast', 5 * 60, 10 * 60 + 30],
  ['lunch', 10 * 60 + 30, 14 * 60 + 30],
  ['dinner', 18 * 60 + 30, 22 * 60 + 30],
];

/** What a meal noted at `time` ("HH:MM") most likely is; snack between meals. */
export function likelyMoment(time: string): MealMoment {
  const [h, m] = time.split(':').map(Number);
  const minutes = (h ?? 0) * 60 + (m ?? 0);
  return WINDOWS.find(([, from, to]) => minutes >= from && minutes < to)?.[0] ?? 'snack';
}

// --- Figures -------------------------------------------------------------------------------

export function grams(value: number): string {
  return copy.unit.g(number(value));
}

export function kcal(value: number): string {
  return copy.unit.kcal(number(value));
}

export function bandText(band: [number, number], unit: 'g' | 'kcal'): string {
  return unit === 'g' ? copy.band.g(number(band[0]), number(band[1])) : copy.band.kcal(number(band[0]), number(band[1]));
}

export type GaugeWord = 'under' | 'within' | 'over';

/** The bands to draw: null for a target nobody set. */
export interface Bands {
  protein_g: [number, number] | null;
  kcal: [number, number] | null;
}

/** An older server names no `targets_set`: its targets are all drawn. */
export function bandsOf(targets: { protein_g: [number, number]; kcal: [number, number] }, set?: string[]): Bands {
  return {
    protein_g: !set || set.includes('protein_g') ? targets.protein_g : null,
    kcal: !set || set.includes('kcal') ? targets.kcal : null,
  };
}

export const HEADROOM = 1.25;

export interface GaugeFigures {
  /** 0 to 1 of a track that runs a quarter past the band's top. */
  fill: number;
  bandFrom: number;
  bandTo: number;
  state: GaugeWord;
}

export function gauge(value: number, band: [number, number]): GaugeFigures {
  const low = Math.min(band[0], band[1]);
  const high = Math.max(band[0], band[1]);
  const scale = high * HEADROOM;
  const part = (x: number) => (scale > 0 ? Math.min(Math.max(x, 0), scale) / scale : x > 0 ? 1 : 0);
  return {
    fill: part(value),
    bandFrom: part(low),
    bandTo: part(high),
    state: value < low ? 'under' : value > high ? 'over' : 'within',
  };
}

export function gaugeWord(state: GaugeWord): string {
  return copy.gauge[state];
}

/** "Estimé par <assistant>, 3 repas.", "<assistant> a estimé 2 repas sur 3.", or null with no meal. */
export function estimateStatus(totals: MealTotals, corrected: number): string | null {
  if (totals.meals <= 0) return null;
  const byAssistant = Math.max(totals.estimated - corrected, 0);
  if (byAssistant >= totals.meals) return copy.status.all(totals.meals);
  if (totals.estimated === 0) return copy.status.none;
  if (corrected === 0) return copy.status.partial(byAssistant, totals.meals);
  if (byAssistant === 0) return copy.status.user(corrected, totals.meals);
  return copy.status.mixed(byAssistant, totals.meals, corrected);
}

// --- Estimates -----------------------------------------------------------------------------

export type EstimateState = 'estimating' | 'shown' | 'unavailable';

/** API §9.2: in `estimating` → under way; `estimate` set → shown; else unavailable. */
export function estimateState(meal: Meal, estimating: readonly string[]): EstimateState {
  if (estimating.includes(meal.id)) return 'estimating';
  return meal.estimate ? 'shown' : 'unavailable';
}

// --- The day's advice ----------------------------------------------------------------------

export type AdviceView =
  | { kind: 'hidden' }
  /** Nothing yet, the assistant is on it. */
  | { kind: 'waiting' }
  /** Nothing, and nothing under way: the person can ask. */
  | { kind: 'ask' }
  /** `busy`: a new one is under way; `stale`: the meals changed since it was made. */
  | { kind: 'shown'; advice: Advice; busy: boolean; stale: boolean };

/** What the advice card shows for a day of `meals` meals (API §9.2, "The day's advice"). */
export function adviceView(day: MealsResponse, meals: number): AdviceView {
  if (meals === 0 || day.advising === undefined) return { kind: 'hidden' };
  const advising = day.advising === true;
  const advice = day.advice ?? null;
  if (!advice) {
    if (advising) return { kind: 'waiting' };
    // An estimate under way starts an advice by itself once it is done.
    return day.estimating.length > 0 ? { kind: 'hidden' } : { kind: 'ask' };
  }
  const stale = advice.fresh === false;
  return {
    kind: 'shown',
    advice: { ...advice, summary: advice.summary ?? '', suggestions: advice.suggestions ?? [] },
    busy: advising || (stale && day.estimating.length > 0),
    stale,
  };
}

/** While an estimate or an advice is under way, the day is asked again. */
export function isDayBusy(day: MealsResponse | undefined): boolean {
  return (day?.estimating.length ?? 0) > 0 || day?.advising === true;
}

/** The day's totals from its meals: what the gauges show while a deleted meal waits. */
export function totalsOf(meals: Meal[]): MealTotals {
  const round = (n: number) => Math.round(n * 10) / 10;
  let protein = 0;
  let energy = 0;
  let fat = 0;
  let carbs = 0;
  let estimated = 0;
  for (const meal of meals) {
    if (!meal.estimate) continue;
    estimated += 1;
    protein += meal.estimate.protein_g;
    energy += meal.estimate.kcal;
    fat += meal.estimate.fat_g ?? 0;
    carbs += meal.estimate.carbs_g ?? 0;
  }
  return { protein_g: round(protein), kcal: Math.round(energy), fat_g: round(fat), carbs_g: round(carbs), meals: meals.length, estimated };
}

export interface StripDay {
  date: LocalDay;
  protein_g: number;
  meals: number;
}

export interface DayContent {
  date: LocalDay;
  /** In time order, the hidden ones (a delete waiting behind its toast) left out. */
  meals: Meal[];
  totals: MealTotals;
  corrected: number;
  /** Days before `date` with meals, newest first. */
  previous: MealDay[];
  /** The seven days that end on `date`, oldest first. */
  strip: StripDay[];
  daysWithMeals: Set<LocalDay>;
}

export function dayContent(day: MealsResponse, hidden: ReadonlySet<string> = new Set()): DayContent {
  const meals = day.meals.filter((meal) => !hidden.has(meal.id)).sort((a, b) => a.time.localeCompare(b.time));
  const totals = meals.length === day.meals.length ? day.totals : totalsOf(meals);
  const byDate = new Map(day.days.map((summary) => [summary.date, summary]));
  const strip = Array.from({ length: 7 }, (_, index) => {
    const date = addDays(day.date, index - 6);
    if (date === day.date) return { date, protein_g: totals.protein_g, meals: totals.meals };
    const summary = byDate.get(date);
    return { date, protein_g: summary?.protein_g ?? 0, meals: summary?.meals ?? 0 };
  });
  const daysWithMeals = new Set(day.days.filter((summary) => summary.meals > 0).map((summary) => summary.date));
  if (totals.meals > 0) daysWithMeals.add(day.date);
  else daysWithMeals.delete(day.date);
  return {
    date: day.date,
    meals,
    totals,
    corrected: meals.filter((meal) => meal.estimate?.by === 'user').length,
    previous: day.days.filter((summary) => summary.date < day.date).sort((a, b) => b.date.localeCompare(a.date)),
    strip,
    daysWithMeals,
  };
}

/** "1,5" ("1.5" in English), "2": a portion count. */
export function portions(value: number): string {
  return number(value, 2);
}

// --- Decimal fields ------------------------------------------------------------------------

/** A typed figure ("12,5", "12.5", "") as a number, null when empty, NaN when unreadable. */
export function parseFigure(text: string): number | null {
  const clean = text.replace(/[\s  ]/g, '').replace(',', '.');
  if (clean === '') return null;
  return /^\d+(\.\d+)?$/.test(clean) ? Number(clean) : Number.NaN;
}

export function figureText(value: number | null | undefined): string {
  if (value === null || value === undefined) return '';
  const text = String(Math.round(value * 10) / 10);
  return language() === 'fr' || language() === 'es' ? text.replace('.', ',') : text;
}
