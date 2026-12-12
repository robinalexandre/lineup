/**
 * What Rappels shows, as pure functions of the reminders and today (the native
 * `ReminderText`, `ReminderSections`, `ReminderRepeat`, `ReminderDraft` and the offers of
 * `ReminderActions`). Days are local `YYYY-MM-DD` strings, read in the browser's time zone.
 */

import type { Reminder, ReminderForm, ReminderState } from '../../api/reminders';
import type { Space } from '../../api/types';
import { shortDate, timeOfDay } from '../../shared/format';
import { compareText, listOf, locale } from '../../shared/i18n';
import { remindersCopy as copy } from './copy';
import { offers } from '../../shared/assistant';

// --- Days and moments ----------------------------------------------------------------------

export interface Clock {
  hour: number;
  minute: number;
}

export interface Moment {
  day: string;
  time: Clock | null;
}

const pad = (n: number) => String(n).padStart(2, '0');

export function dayKey(date: Date): string {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** Local noon of a day, so no time zone change moves it to another day. */
export function dayDate(day: string): Date {
  const [y, m, d] = day.split('-').map(Number);
  return new Date(y ?? 1970, (m ?? 1) - 1, d ?? 1, 12);
}

export function addDays(day: string, n: number): string {
  const date = dayDate(day);
  date.setDate(date.getDate() + n);
  return dayKey(date);
}

export function daysUntil(from: string, to: string): number {
  return Math.round((dayDate(to).getTime() - dayDate(from).getTime()) / 86_400_000);
}

/** 0 for Monday through 6 for Sunday. */
export function weekdayFromMonday(day: string): number {
  return (dayDate(day).getDay() + 6) % 7;
}

export function parseClock(text: string | null | undefined): Clock | null {
  const match = /^(\d{1,2}):(\d{2})$/.exec((text ?? '').trim());
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  return hour < 24 && minute < 60 ? { hour, minute } : null;
}

export function clockText(clock: Clock): string {
  return `${pad(clock.hour)}:${pad(clock.minute)}`;
}

export function parseLocalMoment(text: string | null | undefined): Moment | null {
  const match = /^(\d{4}-\d{2}-\d{2})(?:[ T](\d{2}:\d{2}))?$/.exec((text ?? '').trim());
  if (!match) return null;
  return { day: match[1]!, time: match[2] ? parseClock(match[2]) : null };
}

export function momentValue(moment: Moment): string {
  return moment.time ? `${moment.day} ${clockText(moment.time)}` : moment.day;
}

// --- Repetition ----------------------------------------------------------------------------

export type Repeat =
  | { kind: 'never' }
  | { kind: 'daily' }
  | { kind: 'weekdays' }
  | { kind: 'monthly' }
  /** Weekdays, 0 for Monday through 6 for Sunday. */
  | { kind: 'weekly'; days: number[] }
  | { kind: 'everyDays'; count: number }
  /** A value this app does not understand, kept and written back as it is. */
  | { kind: 'unknown'; raw: string };

const WEEKDAY_KEYS = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
/** The weekdays the quick add line reads in French, Monday first. */
const FRENCH_WEEKDAYS = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/** "lundi", "Monday": a weekday's name in the app's language, 0 for Monday. */
export function weekdayName(day: number): string {
  return copy.weekdays[day] ?? '';
}

/** "L", "M": a weekday's initial in the app's language, 0 for Monday. */
export function weekdayLetter(day: number): string {
  return copy.weekdayLetters[day] ?? '';
}

function weekdayNamed(name: string): number | null {
  const exact = WEEKDAY_KEYS.indexOf(name);
  if (exact >= 0) return exact;
  if (name.length < 3) return null;
  const prefix = WEEKDAY_KEYS.findIndex((key) => key.startsWith(name));
  return prefix >= 0 ? prefix : null;
}

export function parseRepeat(every: string | null | undefined): Repeat {
  const raw = (every ?? '').trim();
  if (!raw) return { kind: 'never' };
  const value = raw.toLowerCase();
  if (['day', 'daily', '1 day', '1 days'].includes(value)) return { kind: 'daily' };
  if (value === 'weekday' || value === 'weekdays') return { kind: 'weekdays' };
  if (value === 'month' || value === 'monthly') return { kind: 'monthly' };
  const interval = /^(\d+)\s*days?$/.exec(value);
  if (interval) {
    const count = Number(interval[1]);
    if (count > 0) return count === 1 ? { kind: 'daily' } : { kind: 'everyDays', count };
  }
  const names = value.split(',').map((part) => part.trim());
  const days = names.map(weekdayNamed);
  if (days.length > 0 && days.every((day) => day !== null)) {
    return { kind: 'weekly', days: [...new Set(days as number[])].sort((a, b) => a - b) };
  }
  return { kind: 'unknown', raw };
}

/** The value the API takes; null for no repetition. */
export function repeatEvery(repeat: Repeat): string | null {
  switch (repeat.kind) {
    case 'never':
      return null;
    case 'daily':
      return 'day';
    case 'weekdays':
      return 'weekday';
    case 'monthly':
      return 'month';
    case 'everyDays':
      return repeat.count === 1 ? 'day' : `${repeat.count} days`;
    case 'weekly':
      return [...repeat.days]
        .sort((a, b) => a - b)
        .map((day) => WEEKDAY_KEYS[day])
        .join(', ');
    case 'unknown':
      return repeat.raw;
  }
}

/** "chaque jour", "en semaine", "chaque lundi et jeudi", "tous les 3 jours", or the raw value. */
export function repeatText(repeat: Repeat): string | null {
  switch (repeat.kind) {
    case 'never':
      return null;
    case 'daily':
      return copy.repeat.day;
    case 'weekdays':
      return copy.repeat.weekday;
    case 'monthly':
      return copy.repeat.month;
    case 'everyDays':
      return copy.repeat.everyDays(repeat.count);
    case 'weekly':
      return copy.repeat.weekly(listOf(repeat.days.map(weekdayName)));
    case 'unknown':
      return repeat.raw;
  }
}

export const repeats = (reminder: Reminder) => reminder.every !== null && reminder.every !== '';

// --- Text ----------------------------------------------------------------------------------

/** How a reminder's dates, times and repetition read in the app's language, relative to `today`. */
export class ReminderText {
  readonly today: string;

  constructor(now: Date) {
    this.today = dayKey(now);
  }

  /** "aujourd’hui", "demain", "hier", "ven." within the coming week, else "5 déc.". */
  day(day: string): string {
    const offset = daysUntil(this.today, day);
    if (offset === 0) return copy.day.today;
    if (offset === 1) return copy.day.tomorrow;
    if (offset === -1) return copy.day.yesterday;
    if (offset >= 2 && offset <= 6) return new Intl.DateTimeFormat(locale(), { weekday: 'short' }).format(dayDate(day));
    return this.dayAndMonth(day);
  }

  /** "5 déc.", with the year outside this one. */
  dayAndMonth(day: string): string {
    return shortDate(dayDate(day), dayDate(this.today));
  }

  /** "jeudi 26 novembre". */
  longDay(day: string): string {
    const date = dayDate(day);
    const sameYear = date.getFullYear() === dayDate(this.today).getFullYear();
    return new Intl.DateTimeFormat(locale(), {
      weekday: 'long',
      day: 'numeric',
      month: 'long',
      ...(sameYear ? {} : { year: 'numeric' }),
    }).format(date);
  }

  time(clock: Clock): string {
    return timeOfDay(clock.hour, clock.minute);
  }

  /** "demain 9 h 00", or the day alone. */
  moment(moment: Moment): string {
    return moment.time ? `${this.day(moment.day)} ${this.time(moment.time)}` : this.day(moment.day);
  }

  /** "8 h 00 et 20 h 00". */
  times(times: string[]): string {
    const clocks = times
      .map(parseClock)
      .filter((clock): clock is Clock => clock !== null)
      .sort((a, b) => a.hour - b.hour || a.minute - b.minute);
    return listOf(clocks.map((clock) => this.time(clock)));
  }

  /** A repeating reminder marked done today: checked until its next time. */
  isDoneToday(reminder: Reminder): boolean {
    return repeats(reminder) && reminder.state !== 'past' && reminder.done === this.today;
  }

  untilText(day: string): string {
    return copy.context.until(this.dayAndMonth(day));
  }

  /** "terminé aujourd’hui", "terminé hier", "terminé le 24 nov.". */
  closedText(day: string): string {
    const offset = daysUntil(this.today, day);
    if (offset === 0 || offset === -1) return copy.context.closedRelative(this.day(day));
    return copy.context.closedOn(this.dayAndMonth(day));
  }

  /** The parts of a row's context line, in order ("ven. · 9 h 00 · jusqu’au 5 déc."). */
  context(reminder: Reminder): string[] {
    const parts: string[] = [];
    const repetition = repeatText(parseRepeat(reminder.every));
    const until = parseLocalMoment(reminder.until)?.day ?? null;
    if (reminder.state === 'past') {
      const closed = parseLocalMoment(reminder.closed);
      if (closed) parts.push(this.closedText(closed.day));
      if (repetition) parts.push(repetition);
      return parts;
    }
    if (reminder.state === 'expired') {
      if (until) parts.push(copy.context.expired(this.dayAndMonth(until)));
      if (repetition) parts.push(repetition);
      return parts;
    }
    const on = parseLocalMoment(reminder.on);
    if (repeats(reminder)) {
      if (reminder.state === 'due') parts.push(copy.context.due);
      if (repetition) parts.push(repetition);
      const next = parseLocalMoment(reminder.next);
      if (next) parts.push(copy.context.next(this.moment(next)));
      else if (reminder.times && reminder.times.length > 0) parts.push(this.times(reminder.times));
      else if (on?.time) parts.push(this.time(on.time));
      if (reminder.done === this.today) parts.push(copy.context.doneToday);
      if (until) parts.push(this.untilText(until));
    } else if (on) {
      parts.push(this.day(on.day));
      if (on.time) parts.push(this.time(on.time));
      if (until) parts.push(this.untilText(until));
    }
    return parts;
  }

  /** "Demain" of "Reporter", at the reminder's own time. */
  tomorrow(reminder: Reminder): Moment {
    return { day: addDays(this.today, 1), time: parseLocalMoment(reminder.on)?.time ?? null };
  }

  /** "Lundi prochain" (a week from today on a Monday), at the reminder's own time. */
  nextMonday(reminder: Reminder): Moment {
    return {
      day: addDays(this.today, 7 - weekdayFromMonday(this.today)),
      time: parseLocalMoment(reminder.on)?.time ?? null,
    };
  }
}

export function capitalised(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** The last path part of `where` (`dev/shop` → `shop`), its badge in the list. */
export function folderName(reminder: Reminder): string | null {
  if (!reminder.where) return null;
  return reminder.where.split('/').filter(Boolean).pop() ?? null;
}

// --- Sections and groups -------------------------------------------------------------------

export type SectionKind = 'now' | 'later' | 'expired';
export type GroupIcon = 'tag' | 'folder' | 'machine' | 'general';

export interface ReminderGroup {
  /** `group:maison`, `folder:shop-api`, `machine:mac` or `general`. */
  key: string;
  name: string;
  icon: GroupIcon;
  reminders: Reminder[];
}

export interface ReminderSection {
  kind: SectionKind;
  groups: ReminderGroup[];
  count: number;
}

export function groupKey(reminder: Reminder): Omit<ReminderGroup, 'reminders'> {
  if (reminder.group) return { key: `group:${reminder.group.toLowerCase()}`, name: reminder.group, icon: 'tag' };
  const folder = folderName(reminder);
  if (folder) return { key: `folder:${folder}`, name: folder, icon: 'folder' };
  if (reminder.machine) {
    return { key: `machine:${reminder.machine}`, name: copy.group.machineOnly(reminder.machine), icon: 'machine' };
  }
  return { key: 'general', name: copy.group.general, icon: 'general' };
}

/** Soonest first: `next` for a repeating reminder, else `on`; then the title. */
export function soonestFirst(a: Reminder, b: Reminder): number {
  const left = a.next ?? a.on ?? '';
  const right = b.next ?? b.on ?? '';
  if (left !== right) return left < right ? -1 : 1;
  return compareText(a.title, b.title);
}

/** "Général" first, then the groups in the order of their first reminder. */
export function grouped(reminders: Reminder[]): ReminderGroup[] {
  const groups: ReminderGroup[] = [];
  for (const reminder of reminders) {
    const key = groupKey(reminder);
    const group = groups.find((g) => g.key === key.key);
    if (group) group.reminders.push(reminder);
    else groups.push({ ...key, reminders: [reminder] });
  }
  return [...groups.filter((g) => g.key === 'general'), ...groups.filter((g) => g.key !== 'general')];
}

const SECTION_OF: Record<string, SectionKind> = { due: 'now', expired: 'expired' };

/** Maintenant, À venir and Expirés (each grouped), and Terminés, newest first. */
export function reminderSections(reminders: Reminder[]): { open: ReminderSection[]; past: Reminder[] } {
  const buckets: Record<SectionKind, Reminder[]> = { now: [], later: [], expired: [] };
  const past: Reminder[] = [];
  for (const reminder of reminders) {
    if (reminder.state === 'past') past.push(reminder);
    else buckets[SECTION_OF[reminder.state] ?? 'later'].push(reminder);
  }
  const open = (['now', 'later', 'expired'] as SectionKind[])
    .filter((kind) => buckets[kind].length > 0)
    .map((kind) => {
      const list = [...buckets[kind]].sort(soonestFirst);
      return { kind, groups: grouped(list), count: list.length };
    });
  past.sort((a, b) => ((a.closed ?? '') < (b.closed ?? '') ? 1 : (a.closed ?? '') > (b.closed ?? '') ? -1 : 0));
  return { open, past };
}

// --- Actions -------------------------------------------------------------------------------

/** What the row and the detail offer, in the order of DESIGN §4.3. */
export interface ReminderOffer {
  complete: boolean;
  snooze: boolean;
  stop: boolean;
  restore: boolean;
  delete: boolean;
  edit: boolean;
  move: boolean;
  /** « Envoyer à <assistant>… »: an open reminder, as a request in its chat. */
  sendToAssistant: boolean;
}

const NOTHING: ReminderOffer = {
  complete: false,
  snooze: false,
  stop: false,
  restore: false,
  delete: false,
  edit: false,
  move: false,
  sendToAssistant: false,
};

/** `readOnly`: the config repo does not answer (`502`), so nothing is offered (DESIGN §10). */
export function reminderOffer(reminder: Reminder, text: ReminderText, readOnly = false): ReminderOffer {
  if (readOnly) return NOTHING;
  if (reminder.state === 'past') return { ...NOTHING, restore: true, delete: true };
  return {
    ...NOTHING,
    delete: true,
    complete: !text.isDoneToday(reminder),
    snooze: reminder.editable,
    stop: repeats(reminder),
    edit: reminder.editable,
    move: reminder.editable,
    sendToAssistant: offers('requests'),
  };
}

/** A write the list shows at once, before (or while) it is sent. */
export type ReminderWrite =
  | { kind: 'done'; stop: boolean }
  | { kind: 'snooze'; on: string }
  | { kind: 'restore' }
  | { kind: 'delete' };

/** The reminder as it will be once `write` is applied; null when it leaves the list. */
export function applyWrite(reminder: Reminder, write: ReminderWrite, now: Date): Reminder | null {
  const today = dayKey(now);
  switch (write.kind) {
    case 'delete':
      return null;
    case 'done':
      if (repeats(reminder) && !write.stop) {
        return { ...reminder, done: today, state: reminder.state === 'due' ? 'later' : reminder.state };
      }
      return { ...reminder, state: 'past', closed: `${today} ${clockText({ hour: now.getHours(), minute: now.getMinutes() })}` };
    case 'snooze':
      return { ...reminder, on: write.on, state: 'later' satisfies ReminderState };
    case 'restore':
      return { ...reminder, state: 'later', closed: null };
  }
}

// --- The form ------------------------------------------------------------------------------

export type RepeatChoice = 'never' | 'daily' | 'weekdays' | 'startWeekday' | 'monthly' | 'custom' | 'asIs';
export type CustomMode = 'days' | 'interval';
export type DraftField = 'title' | 'on' | 'until' | 'times' | 'group' | 'details';

export const TITLE_LIMIT = 200;
export const GROUP_LIMIT = 80;
export const DETAILS_LIMIT = 4000;

export interface ReminderDraft {
  title: string;
  start: string;
  hasTime: boolean;
  time: string;
  choice: RepeatChoice;
  customMode: CustomMode;
  customDays: number[];
  interval: number;
  times: string[];
  hasUntil: boolean;
  until: string;
  space: Space;
  group: string;
  details: string;
  /** The `every` of an existing reminder that the form cannot show, kept as it is. */
  unknownEvery: string | null;
  /** Read-only here: kept by the server on save. */
  folder: string | null;
  machine: string | null;
}

export function newDraft(today: string, space: Space): ReminderDraft {
  return {
    title: '',
    start: today,
    hasTime: false,
    time: '09:00',
    choice: 'never',
    customMode: 'days',
    customDays: [],
    interval: 2,
    times: [],
    hasUntil: false,
    until: today,
    space,
    group: '',
    details: '',
    unknownEvery: null,
    folder: null,
    machine: null,
  };
}

function withRepeat(draft: ReminderDraft, repeat: Repeat): ReminderDraft {
  switch (repeat.kind) {
    case 'never':
      return { ...draft, choice: 'never' };
    case 'daily':
      return { ...draft, choice: 'daily' };
    case 'weekdays':
      return { ...draft, choice: 'weekdays' };
    case 'monthly':
      return { ...draft, choice: 'monthly' };
    case 'weekly': {
      const start = weekdayFromMonday(draft.start);
      const onStart = repeat.days.length === 1 && repeat.days[0] === start;
      return { ...draft, choice: onStart ? 'startWeekday' : 'custom', customMode: 'days', customDays: repeat.days };
    }
    case 'everyDays':
      return { ...draft, choice: 'custom', customMode: 'interval', interval: repeat.count };
    case 'unknown':
      return { ...draft, choice: 'asIs', unknownEvery: repeat.raw };
  }
}

export function draftFrom(reminder: Reminder, today: string): ReminderDraft {
  const on = parseLocalMoment(reminder.on);
  const start = on?.day ?? today;
  const until = parseLocalMoment(reminder.until)?.day ?? null;
  const base: ReminderDraft = {
    ...newDraft(today, reminder.space),
    title: reminder.title,
    start,
    hasTime: on?.time !== null && on?.time !== undefined,
    time: on?.time ? clockText(on.time) : '09:00',
    times: reminder.times ?? [],
    hasUntil: until !== null,
    until: until ?? start,
    group: reminder.group ?? '',
    details: reminder.details === reminder.title ? '' : reminder.details,
    folder: reminder.where,
    machine: reminder.machine,
  };
  return withRepeat(base, parseRepeat(reminder.every));
}

export function draftRepeat(draft: ReminderDraft): Repeat {
  const startDay = weekdayFromMonday(draft.start);
  switch (draft.choice) {
    case 'never':
      return { kind: 'never' };
    case 'daily':
      return { kind: 'daily' };
    case 'weekdays':
      return { kind: 'weekdays' };
    case 'startWeekday':
      return { kind: 'weekly', days: [startDay] };
    case 'monthly':
      return { kind: 'monthly' };
    case 'custom':
      if (draft.customMode === 'interval') return { kind: 'everyDays', count: Math.max(draft.interval, 2) };
      return { kind: 'weekly', days: draft.customDays.length > 0 ? [...draft.customDays].sort() : [startDay] };
    case 'asIs':
      return draft.unknownEvery ? { kind: 'unknown', raw: draft.unknownEvery } : { kind: 'never' };
  }
}

/** The checks of DESIGN §6.5, before anything is sent. */
export function draftProblems(draft: ReminderDraft): Partial<Record<DraftField, string>> {
  const problems: Partial<Record<DraftField, string>> = {};
  if (!draft.title.trim()) problems.title = copy.form.titleError;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(draft.start)) problems.on = copy.form.startError;
  if (draft.hasUntil && draft.until < draft.start) problems.until = copy.form.untilError;
  return problems;
}

/** The body of `POST /reminders` and `PUT /reminders/{id}`. */
export function draftForm(draft: ReminderDraft): ReminderForm {
  const every = repeatEvery(draftRepeat(draft));
  const times = [...new Set(draft.times.filter((t) => parseClock(t)))].sort();
  const group = draft.group.trim().slice(0, GROUP_LIMIT);
  return {
    title: draft.title.trim().replace(/\s+/g, ' ').slice(0, TITLE_LIMIT),
    on: draft.hasTime && parseClock(draft.time) ? `${draft.start} ${draft.time}` : draft.start,
    until: draft.hasUntil ? draft.until : null,
    every,
    times: every !== null && times.length > 0 ? times : null,
    group: group || null,
    details: draft.details.trim().slice(0, DETAILS_LIMIT),
    space: draft.space,
  };
}

/**
 * The reminder as it will be once the hub has a form that waits in the outbox: the edited one
 * with the form's values, or a new one under a provisional id. Not editable until the hub
 * answered, which replaces it.
 */
export function provisionalReminder(form: ReminderForm, original: Reminder | undefined, key: string, now = new Date()): Reminder {
  const day = form.on?.slice(0, 10) ?? dayKey(now);
  return {
    id: original?.id ?? `pending-${key}`,
    rev: original?.rev ?? '',
    state: original && original.state !== 'due' && original.state !== 'later' ? original.state : day <= dayKey(now) ? 'due' : 'later',
    next: form.on,
    done: original?.done ?? null,
    closed: original?.closed ?? null,
    where: original?.where ?? null,
    machine: original?.machine ?? null,
    ...form,
    editable: false,
  };
}

/** The server's `detail` is English: the form shows its own words for the fields it knows. */
export function fieldMessage(field: string | undefined): string | null {
  switch (field) {
    case 'title':
      return copy.form.titleError;
    case 'on':
      return copy.form.startError;
    case 'until':
      return copy.form.untilError;
    case 'times':
    case 'every':
      return copy.form.repeatError;
    case undefined:
      return copy.detail.readOnly;
    default:
      return null;
  }
}

// --- Quick add -----------------------------------------------------------------------------

export interface QuickReminder {
  title: string;
  moment: Moment;
}

const DAY_WORDS: Record<string, number> = {
  "aujourd'hui": 0,
  'aujourd’hui': 0,
  demain: 1,
  'après-demain': 2,
  today: 0,
  tomorrow: 1,
};

/** "9h", "9h30", "09:30", and in English "9am", "9:30pm". */
function quickClock(word: string): Clock | null {
  const french = /^(\d{1,2})(?:h(\d{2})?|:(\d{2}))$/.exec(word);
  if (french) {
    const hour = Number(french[1]);
    const minute = Number(french[2] ?? french[3] ?? 0);
    return hour < 24 && minute < 60 ? { hour, minute } : null;
  }
  const english = /^(\d{1,2})(?::(\d{2}))?(am|pm)$/.exec(word);
  if (!english) return null;
  const hour = Number(english[1]);
  const minute = Number(english[2] ?? 0);
  if (hour < 1 || hour > 12 || minute >= 60) return null;
  return { hour: (hour % 12) + (english[3] === 'pm' ? 12 : 0), minute };
}

/** A weekday the quick add line reads, in French or English ("lundi", "monday"), 0 for Monday. */
function quickWeekday(word: string): number {
  const french = FRENCH_WEEKDAYS.indexOf(word);
  return french >= 0 ? french : WEEKDAY_KEYS.indexOf(word);
}

/**
 * "appeler le comptable demain 9h": a title, then an optional day ("aujourd’hui", "demain",
 * "après-demain", a weekday) and an optional time ("9h", "9h30", "09:30"), as the palette
 * of DESIGN §3.5 reads them; the English words ("tomorrow", "monday", "9am") are read too.
 * No day means today.
 */
export function parseQuickAdd(input: string, today: string): QuickReminder | null {
  const words = input.trim().split(/\s+/).filter(Boolean);
  let time: Clock | null = null;
  let day: string | null = null;
  for (let i = 0; i < 2 && words.length > 1; i += 1) {
    const last = words[words.length - 1]!.toLowerCase();
    const clock: Clock | null = time ? null : quickClock(last);
    if (clock) {
      time = clock;
      words.pop();
      continue;
    }
    if (!day && last in DAY_WORDS) {
      day = addDays(today, DAY_WORDS[last]!);
      words.pop();
      continue;
    }
    const weekday = quickWeekday(last);
    if (!day && weekday >= 0) {
      const gap = (weekday - weekdayFromMonday(today) + 7) % 7 || 7;
      day = addDays(today, gap);
      words.pop();
      continue;
    }
    break;
  }
  const title = words.join(' ');
  if (!title) return null;
  return { title: capitalised(title), moment: { day: day ?? today, time } };
}
