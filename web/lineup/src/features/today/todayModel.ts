/**
 * What Aujourd'hui shows, as pure functions of the overview, the scope and the time (the
 * native `TodayLayout`, `TodaySentence`, `TodayMapping`). The screen only renders this.
 */

import type { Feature } from '../../api/about';
import { isTerminalRow, type AssistantTask, type AttentionItem, type Overview, type Reminder, type SessionSummary } from '../../api/overview';
import type { Scope, SourceName } from '../../api/types';
import { paths } from '../../app/links';
import { itemStatusOf, type ItemStatus } from '../../design/components';
import { itemWorkStatus } from '../../shared/workStatus';
import { clock, daysBetween, parseInstant, parseMoment, relativeDay, shortDate, spokenTime, timeOfDay } from '../../shared/format';
import { offers } from '../../shared/assistant';
import { level, type Freshness } from '../../shared/freshness';
import { inScope } from '../../shared/scope';
import { todayCopy, type TodaySectionId } from './copy';

export const ATTENTION_LIMIT = 5;
export const RESUME_LIMIT = 3;
/** "Depuis hier" is a morning section. */
export const SINCE_YESTERDAY_UNTIL_HOUR = 11;
/** An assistant task reads "maintenant" for this long after it was due. */
export const TASK_NOW_WINDOW_MS = 15 * 60_000;

export type FailingSource = 'github' | 'ado' | 'notes';

export interface TodayLayout {
  sections: TodaySectionId[];
  attention: AttentionItem[];
  failures: FailingSource[];
}

function hasRowsOf(source: FailingSource, overview: Overview): boolean {
  const items = [
    ...overview.attention,
    ...overview.running,
    ...overview.news,
    ...overview.since_yesterday,
    ...overview.ready,
  ];
  if (source === 'github') return items.some((item) => item.host === 'github');
  if (source === 'ado') return items.some((item) => item.host === 'ado');
  return (
    items.some((item) => item.kind === 'reminder' || item.kind === 'handoff' || item.kind === 'task') ||
    overview.today.reminders_later.length > 0 ||
    overview.today.tasks.length > 0
  );
}

/**
 * A source the overview could not read: it reports errors and has no usable data, never
 * refreshed or stale with no row left from it (native `SourceFailure`).
 */
export function failingSources(overview: Overview, scope: Scope, now: Date): FailingSource[] {
  const all: FailingSource[] = ['github', 'ado', 'notes'];
  return all.filter((source) => {
    if (source !== 'notes' && scope === 'perso') return false;
    const value = overview.sources[source];
    if (!value || value.errors.length === 0) return false;
    if (!value.refreshed_at) return true;
    return level({ source, value }, now) === 'stale' && !hasRowsOf(source, overview);
  });
}

/** The sections to show, in DESIGN §5's order, each only when it has something. */
export function todayLayout(overview: Overview, scope: Scope, now: Date): TodayLayout {
  const attention = inScope(overview.attention, scope);
  const failures = failingSources(overview, scope, now);
  const today = overview.today;
  const sections: TodaySectionId[] = [];
  if (attention.length > 0 || failures.length > 0) sections.push('attention');
  if (inScope(overview.running, scope).length > 0) sections.push('running');
  if (inScope(overview.news, scope).length > 0) sections.push('news');
  if (
    scope !== 'perso' &&
    now.getHours() < SINCE_YESTERDAY_UNTIL_HOUR &&
    inScope(overview.since_yesterday, scope).length > 0
  ) {
    sections.push('sinceYesterday');
  }
  const hasToday =
    inScope(today.reminders_later, scope).length > 0 ||
    inScope(today.tasks, scope).length > 0 ||
    (scope !== 'pro' && (today.meals !== null || today.last_workout !== null));
  if (hasToday) sections.push('today');
  if (scope !== 'perso' && inScope(overview.recent_sessions, scope).length > 0) sections.push('resume');
  if (inScope(overview.ready, scope).length > 0) sections.push('ready');
  return { sections, attention, failures };
}

// --- The sentence ------------------------------------------------------------------------

/** "aujourd’hui à 17 h 30", "demain à 9 h", "lundi à 9 h", "le 3 déc. à 9 h". */
export function whenText(date: Date, now: Date): string {
  const gap = daysBetween(now, date);
  const time = spokenTime(date.getHours(), date.getMinutes());
  if (gap >= 0 && gap <= 6) return todayCopy.sentence.whenDay(relativeDay(date, now), time);
  return todayCopy.sentence.whenDate(shortDate(date, now), time);
}

/** The first reminder of later today still ahead of `now`. */
export function nextReminder(reminders: Reminder[], now: Date): Date | null {
  const dates = reminders
    .map((reminder) => parseMoment(reminder.next ?? reminder.on))
    .filter((moment) => moment !== null && moment.hasTime && moment.date > now)
    .map((moment) => moment!.date);
  if (dates.length === 0) return null;
  return dates.reduce((a, b) => (a < b ? a : b));
}

export interface TodaySentence {
  count: number;
  headline: string;
  /** Only when nothing waits: "Dernière vérification à 14:32. Prochain rappel demain à 9 h." */
  detail: string | null;
}

export function todaySentence(overview: Overview, scope: Scope, checkedAt: Date | null, now: Date): TodaySentence {
  const count = inScope(overview.attention, scope).length;
  if (count > 0) return { count, headline: todayCopy.sentence.count(count), detail: null };
  const lines: string[] = [];
  if (checkedAt) lines.push(todayCopy.sentence.checked(clock(checkedAt)));
  const next = nextReminder(inScope(overview.today.reminders_later, scope), now);
  if (next) lines.push(todayCopy.sentence.nextReminder(whenText(next, now)));
  return { count, headline: todayCopy.sentence.none, detail: lines.length > 0 ? lines.join(' ') : null };
}

// --- Rows ----------------------------------------------------------------------------------

export function reasonPhrase(reason: string): string | null {
  return (todayCopy.reason as Record<string, string>)[reason] ?? null;
}

/** A row's reason in words; a terminal row says why its session waits, whatever the reason's name. */
export function itemReasonPhrase(item: AttentionItem): string | null {
  if (isTerminalRow(item)) return todayCopy.terminal.reason[item.reason] ?? todayCopy.terminal.fallback;
  return reasonPhrase(item.reason);
}

/** DESIGN §4.2 from the server's tone, sharpened by the reason (`shared/workStatus`). */
export function itemStatus(item: AttentionItem): ItemStatus {
  return itemStatusOf(itemWorkStatus(item));
}

/** Refs of dev items are drawn monospaced (`widgets #412`); the others are plain text. */
export function isRef(item: AttentionItem): boolean {
  return item.kind === 'pr' || item.kind === 'review' || item.kind === 'build' || item.kind === 'issue';
}

/** Feminine nouns, for "non lue". */
export function isFeminine(item: AttentionItem): boolean {
  return item.kind === 'pr' || item.kind === 'review' || item.kind === 'issue' || item.kind === 'task';
}

export interface RowLink {
  to: string | null;
  state?: { space: string };
  /** A page outside the app: a deployment's run on GitHub (the web app has no deployments screen). */
  href?: string;
}

/** Where a row leads: the deep link path of its kind (`app/links.ts`). */
/** The feature an attention item belongs to, as `GET /about` names it. */
function itemFeature(item: AttentionItem): Feature | null {
  switch (item.kind) {
    case 'pr':
    case 'review':
    case 'build':
    case 'issue':
      return 'dev';
    case 'reminder':
      return 'reminders';
    case 'handoff':
      return 'handoffs';
    case 'task':
      return 'tasks';
    case 'session':
    case 'prompt':
    case 'terminal':
      return 'sessions';
    case 'deployment':
      return 'dev';
    case 'tool':
      return 'mcp_server';
    default:
      return item.reason === 'estimated' ? 'meals' : null;
  }
}

/**
 * The overview without what belongs to a feature turned off on the hub (docs/hub-api.md
 * §2.5), so no section, card or row leads to a screen that is not there.
 */
export function offeredOverview(overview: Overview, offered: (feature: Feature) => boolean = offers): Overview {
  const keep = (items: AttentionItem[]) =>
    items.filter((item) => {
      const feature = itemFeature(item);
      return feature === null || offered(feature);
    });
  const today = overview.today;
  return {
    ...overview,
    attention: keep(overview.attention),
    running: keep(overview.running),
    news: keep(overview.news),
    since_yesterday: keep(overview.since_yesterday),
    ready: keep(overview.ready),
    today: {
      reminders_later: offered('reminders') ? today.reminders_later : [],
      tasks: offered('tasks') ? today.tasks : [],
      meals: offered('meals') ? today.meals : null,
      last_workout: offered('guides') ? today.last_workout : null,
    },
    recent_sessions: offered('sessions') ? overview.recent_sessions : [],
  };
}

export function itemLink(item: AttentionItem): RowLink | null {
  switch (item.kind) {
    case 'pr':
      return { to: paths.pr(item.id) };
    case 'review':
      return { to: paths.review(item.id) };
    case 'build':
      return { to: paths.run(item.id) };
    case 'issue':
      return { to: paths.issue(item.id) };
    case 'reminder':
      return { to: paths.reminder(item.id), state: { space: item.space } };
    case 'handoff':
      return { to: paths.handoff(item.id) };
    case 'task':
      return { to: paths.tasks() };
    case 'prompt':
      // Answered in its session, where the prompt waits.
      return item.session_id ? { to: paths.session(item.session_id) } : null;
    case 'terminal':
      // Read in its session; answered in the terminal it runs in.
      return { to: paths.session(item.session_id ?? item.id) };
    case 'deployment':
      return item.url?.startsWith('https://') ? { to: null, href: item.url } : null;
    case 'channel':
      // Settings, where the chat says what happened and what to do.
      return { to: paths.settings() };
    case 'tool':
      // Connected tools, where the exact text is read and allowed or refused.
      return { to: paths.tools() };
    default:
      // "<assistant> a estimé tes repas" comes with no kind of its own.
      return item.reason === 'estimated' ? { to: paths.meals() } : null;
  }
}

/** The "Prêt" summary: "2 PR prêtes à fusionner", "1 issue mise à jour". */
export function readyLines(items: AttentionItem[]): string[] {
  const prs = items.filter((item) => item.kind === 'pr').length;
  const issues = items.filter((item) => item.kind === 'issue').length;
  const rest = items.length - prs - issues;
  const lines: string[] = [];
  if (prs > 0) lines.push(todayCopy.ready.prs(prs));
  if (issues > 0) lines.push(todayCopy.ready.issues(issues));
  if (rest > 0) lines.push(todayCopy.ready.other(rest));
  return lines;
}

/** The title a person reads: the session's own, else its last prompt, else repo@worktree. */
export function sessionTitle(session: SessionSummary): string {
  const place = session.repo ? (session.worktree ? `${session.repo}@${session.worktree}` : session.repo) : null;
  for (const candidate of [session.title, session.last_prompt, place, session.branch]) {
    const text = candidate?.trim();
    if (text) return text;
  }
  return session.id;
}

export function resumeSessions(overview: Overview, scope: Scope): SessionSummary[] {
  return inScope(overview.recent_sessions, scope).slice(0, RESUME_LIMIT);
}

/** "19 h 30" for a reminder of later today. */
export function reminderTime(reminder: Reminder): string | null {
  const moment = parseMoment(reminder.next ?? reminder.on);
  return moment?.hasTime ? timeOfDay(moment.hour, moment.minute) : null;
}

/** "18 h 00" for a run of today, "maintenant" just after it was due, nothing for another day. */
export function taskTime(task: AssistantTask, now: Date): string | null {
  const moment = parseMoment(task.next ?? task.on);
  if (!moment || !moment.hasTime || daysBetween(now, moment.date) !== 0) return null;
  const late = now.getTime() - moment.date.getTime();
  return late >= 0 && late <= TASK_NOW_WINDOW_MS ? todayCopy.task.now : timeOfDay(moment.hour, moment.minute);
}

/** "Dernière séance : mardi · Séance A". */
export function workoutLine(day: string | null, session: string, guideTitle: string, now: Date): string {
  const name = session.trim() || guideTitle;
  const parsed = parseMoment(day);
  if (!parsed) return todayCopy.workout.lastUndated(name);
  return todayCopy.workout.last(relativeDay(parsed.date, now), name);
}

// --- Freshness -----------------------------------------------------------------------------

/** The sources the footer shows in a scope, in order (Azure DevOps and GitHub are Pro). */
export function footerSources(overview: Overview, scope: Scope): Freshness[] {
  const names: SourceName[] = scope === 'perso' ? ['notes'] : ['github', 'ado', 'notes'];
  return names.flatMap((source) => {
    const value = overview.sources[source];
    return value ? [{ source, value }] : [];
  });
}

/** Every distinct error the footer's sources report. */
export function sourceErrors(freshness: Freshness[]): string[] {
  return [...new Set(freshness.flatMap((f) => f.value.errors))];
}

export function checkedAt(overview: Overview, fetchedAt: number): Date | null {
  return fetchedAt > 0 ? new Date(fetchedAt) : parseInstant(overview.generated_at);
}
