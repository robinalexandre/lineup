/** What the Automations screen says about an automation and its runs: pure functions, tested alone. */

import {
  isGithubEvent,
  type Automation,
  type AutomationSpec,
  type GithubTrigger,
  type Run,
  type RunEvent,
  type RunUsage,
  type Target,
  type Trigger,
} from '../../api/automations';
import { isHubError } from '../../api/errors';
import { PasskeyCancelled } from '../../auth/passkey';
import { commonCopy, errorMessage } from '../../shared/copy';
import { shortDate, timeOfDay } from '../../shared/format';
import { locale } from '../../shared/i18n';
import type { WorkStatus } from '../../shared/workStatus';
import { remoteCopy } from '../sessions/remote/copy';
import { agentName, serverCode } from '../sessions/remote/model';
import { automationsCopy as copy } from './copy';

// --- Schedules ---------------------------------------------------------------------------

export type SchedulePreset = 'daily' | 'weekdays' | 'weekly' | 'custom';
export const SCHEDULE_PRESETS: readonly SchedulePreset[] = ['daily', 'weekdays', 'weekly', 'custom'];

/** What the schedule part of the form holds; `day` is 0 (Sunday) to 6. */
export interface ScheduleForm {
  preset: SchedulePreset;
  time: string;
  day: number;
  cron: string;
}

/** A cron line read as one of the shapes people say in words, or null for the others. */
export type ScheduleShape =
  | { kind: 'daily' | 'weekdays'; hour: number; minute: number }
  | { kind: 'weekly'; day: number; hour: number; minute: number }
  | { kind: 'monthly'; date: number; hour: number; minute: number }
  | { kind: 'hourly'; minute: number }
  | { kind: 'everyMinutes'; n: number };

const DAY_NAMES = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];

function whole(text: string, min: number, max: number): number | null {
  if (!/^\d{1,2}$/.test(text)) return null;
  const n = Number(text);
  return n >= min && n <= max ? n : null;
}

function weekday(text: string): number | null {
  const named = DAY_NAMES.indexOf(text.toLowerCase());
  if (named >= 0) return named;
  const n = whole(text, 0, 7);
  return n === null ? null : n % 7;
}

const WEEKDAYS = new Set(['1-5', 'mon-fri']);

export function scheduleShape(cron: string): ScheduleShape | null {
  const line = cron.trim().toLowerCase();
  if (line === '@daily' || line === '@midnight') return { kind: 'daily', hour: 0, minute: 0 };
  if (line === '@hourly') return { kind: 'hourly', minute: 0 };
  if (line === '@weekly') return { kind: 'weekly', day: 0, hour: 0, minute: 0 };
  if (line === '@monthly') return { kind: 'monthly', date: 1, hour: 0, minute: 0 };
  const fields = line.split(/\s+/);
  if (fields.length !== 5) return null;
  const [m, h, dom, mon, dow] = fields as [string, string, string, string, string];
  if (mon !== '*') return null;
  const every = /^\*\/(\d{1,2})$/.exec(m);
  if (every && h === '*' && dom === '*' && dow === '*') {
    const n = Number(every[1]);
    return n >= 1 && n <= 59 ? { kind: 'everyMinutes', n } : null;
  }
  const minute = whole(m, 0, 59);
  if (minute === null) return null;
  if (h === '*' && dom === '*' && dow === '*') return { kind: 'hourly', minute };
  const hour = whole(h, 0, 23);
  if (hour === null) return null;
  if (dom === '*' && dow === '*') return { kind: 'daily', hour, minute };
  if (dom === '*' && WEEKDAYS.has(dow)) return { kind: 'weekdays', hour, minute };
  if (dom === '*') {
    const day = weekday(dow);
    return day === null ? null : { kind: 'weekly', day, hour, minute };
  }
  const date = whole(dom, 1, 31);
  if (date !== null && dow === '*') return { kind: 'monthly', date, hour, minute };
  return null;
}

/** "lundi", "Monday": a weekday's name in the app's language (0 is Sunday). */
export function weekdayName(day: number): string {
  // 4 January 2026 was a Sunday.
  return new Intl.DateTimeFormat(locale(), { weekday: 'long' }).format(new Date(2026, 0, 4 + (day % 7)));
}

/** "Chaque jour à 3 h 00", "Every Monday at 9:00 AM", else the cron line itself. */
export function scheduleSummary(cron: string): string {
  const shape = scheduleShape(cron);
  const words = copy.trigger;
  if (!shape) return words.cron(cron.trim());
  switch (shape.kind) {
    case 'daily':
      return words.daily(timeOfDay(shape.hour, shape.minute));
    case 'weekdays':
      return words.weekdays(timeOfDay(shape.hour, shape.minute));
    case 'weekly':
      return words.weekly(weekdayName(shape.day), timeOfDay(shape.hour, shape.minute));
    case 'monthly':
      return words.monthly(shape.date, timeOfDay(shape.hour, shape.minute));
    case 'hourly':
      return shape.minute === 0 ? words.hourly : words.hourlyAt(shape.minute);
    case 'everyMinutes':
      return words.everyMinutes(shape.n);
  }
}

const pad = (n: number) => String(n).padStart(2, '0');

/** The form's schedule for a cron line: a preset when it is one, else the line as it is. */
export function scheduleFormOf(cron: string | null): ScheduleForm {
  const fallback: ScheduleForm = { preset: 'daily', time: '03:00', day: 1, cron: cron ?? '' };
  if (cron === null) return { ...fallback, cron: '0 3 * * *' };
  const shape = scheduleShape(cron);
  if (shape && (shape.kind === 'daily' || shape.kind === 'weekdays' || shape.kind === 'weekly')) {
    return {
      preset: shape.kind,
      time: `${pad(shape.hour)}:${pad(shape.minute)}`,
      day: shape.kind === 'weekly' ? shape.day : 1,
      cron,
    };
  }
  return { ...fallback, preset: 'custom' };
}

/** "HH:MM" as hour and minute, or null. */
export function parseTime(text: string): { hour: number; minute: number } | null {
  const match = /^(\d{1,2}):(\d{2})$/.exec(text.trim());
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  return hour <= 23 && minute <= 59 ? { hour, minute } : null;
}

/** The cron line a schedule form stands for, or null while it is not one. */
export function cronOf(form: ScheduleForm): string | null {
  if (form.preset === 'custom') return cronLooksRight(form.cron) ? form.cron.trim().split(/\s+/).join(' ') : null;
  const time = parseTime(form.time);
  if (!time) return null;
  const head = `${time.minute} ${time.hour}`;
  if (form.preset === 'daily') return `${head} * * *`;
  if (form.preset === 'weekdays') return `${head} * * 1-5`;
  return `${head} * * ${form.day}`;
}

/** Five fields or an `@` word: the rest is the server's to check (it answers 422 `trigger.cron`). */
export function cronLooksRight(text: string): boolean {
  const line = text.trim();
  if (/^@(hourly|daily|midnight|weekly|monthly|yearly|annually)$/i.test(line)) return true;
  const fields = line.split(/\s+/);
  return fields.length === 5 && fields.every((field) => /^[A-Za-z0-9*/,-]+$/.test(field));
}

/** A moment in this browser's time: "13 déc. · 3 h 00", "Dec 13 · 3:00 AM". */
export function momentText(date: Date, now: Date = new Date()): string {
  return `${shortDate(date, now)} · ${timeOfDay(date.getHours(), date.getMinutes())}`;
}

// --- Targets and triggers ----------------------------------------------------------------

/** "mac · widgets · chore/deps", "Job · me/widgets". */
export function targetSummary(target: Target): string {
  switch (target.kind) {
    case 'session':
      return [target.machine, target.repo, target.branch, target.agent ? agentName(target.agent) : null].filter(Boolean).join(' · ');
    case 'continue':
      return `${copy.more.targetContinue} · ${target.session_id}`;
    case 'job':
      return copy.target.job(target.repo);
    default:
      return copy.target.other(target.name);
  }
}

/** "A pull request is opened · me/widgets · main · mine": a GitHub event with its filters. */
function githubSummary(trigger: GithubTrigger): string {
  const more = copy.more;
  return [
    more.events[trigger.kind] ?? trigger.kind,
    trigger.repo ? more.trackedBy(trigger.repo) : null,
    trigger.branch,
    trigger.label ? copy.run.label(trigger.label) : null,
    trigger.author_me ? more.filterMineSummary : null,
  ]
    .filter(Boolean)
    .join(' · ');
}

export function triggerSummary(trigger: Trigger): string {
  const words = copy.trigger;
  switch (trigger.kind) {
    case 'schedule':
      return scheduleSummary(trigger.cron);
    case 'check_failed':
      return trigger.check ? words.checkFailedNamed(trigger.check, trigger.repo) : words.checkFailed(trigger.repo);
    case 'issue_labeled':
      return words.issueLabeled(trigger.label, trigger.repo);
    case 'webhook':
      return words.webhook;
    case 'other':
      return words.other(trigger.name);
    default:
      return githubSummary(trigger);
  }
}

/** Whether a run of this trigger comes from an outside event, so it runs in `default` mode. */
export function firedByEvent(kind: string): boolean {
  return kind === 'check_failed' || kind === 'issue_labeled' || kind === 'webhook' || isGithubEvent(kind);
}

/** The missed-run grace a schedule shows: nothing from a hub that has none. */
export function graceSummary(trigger: Trigger): string | null {
  return trigger.kind === 'schedule' && trigger.grace_minutes !== null ? copy.more.graceSummary(trigger.grace_minutes) : null;
}

/** "12,345 tokens, about $0.12 at the API's prices": a run's session counts. */
export function usageText(usage: RunUsage): string {
  const tokens = new Intl.NumberFormat(locale()).format(usage.tokens);
  const cost = usage.cost_usd === null ? null : new Intl.NumberFormat(locale(), { style: 'currency', currency: 'USD' }).format(usage.cost_usd);
  return copy.more.run.tokens(tokens, cost);
}

// --- Runs --------------------------------------------------------------------------------

/** A run in the shared vocabulary (DESIGN §4.2): refused is a failure, skipped and queued are idle. */
export function runWorkStatus(run: Run): WorkStatus {
  if (run.status === 'refused') return 'failed';
  if (run.status === 'skipped') return 'idle';
  switch (run.result.state) {
    case 'running':
      return 'working';
    case 'done':
      return 'done';
    case 'failed':
    case 'refused':
      return 'failed';
    default:
      return 'idle';
  }
}

/** Why a run was refused or skipped, in words; the hub's English detail for a code this app does not know. */
export function runCodeText(run: Pick<Run, 'code' | 'detail'>): string {
  const words = copy.run.code;
  if (run.code && words[run.code]) return words[run.code]!;
  return run.detail ?? run.code ?? words.unknown!;
}

export function runStateText(run: Run): string {
  const words = copy.run;
  if (run.status === 'refused') return words.refused(runCodeText(run));
  if (run.status === 'skipped') return words.skipped(runCodeText(run));
  if (run.result.state === 'queued') {
    if (run.result.held === 'open_in_terminal') return remoteCopy.command.heldTerminal;
    if (run.result.held === 'busy') return remoteCopy.command.heldBusy;
  }
  if (run.result.state === 'skipped_precheck') return copy.more.run.skippedPrecheck;
  if (run.result.state === 'precheck_not_accepted') return copy.more.run.precheckNotAccepted;
  return words.state[run.result.state] ?? words.state.unknown!;
}

export function causeText(cause: string): string {
  return copy.run.cause[cause] ?? cause;
}

/** "me/widgets · #12 · check “test”": the facts of the event that started a run. */
export function eventFacts(event: RunEvent | null): string[] {
  if (!event) return [];
  const words = copy.run;
  return [
    event.repo,
    event.number !== null ? words.number(event.number) : null,
    event.check ? words.check(event.check) : null,
    event.label ? words.label(event.label) : null,
    event.branch ? words.branch(event.branch) : null,
    event.author ? copy.more.run.author(event.author) : null,
    event.environment ? copy.more.run.environment(event.environment) : null,
    event.result ? copy.more.run.result(event.result) : null,
  ].filter((fact): fact is string => Boolean(fact));
}

// --- The form ----------------------------------------------------------------------------

/** The hub's own check of `owner/name` (`automations.REPO`). */
export function plainRepo(text: string): boolean {
  return /^[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100}$/.test(text.trim());
}

/** A check's or a label's name as the hub takes it (`automations.NAME`). */
export function plainName(text: string): boolean {
  return /^[\w .:/()[\]#+@-]{1,100}$/u.test(text.trim());
}

/** An automation as the form would send it, to send only what changed. */
export function specOf(automation: Automation): Partial<AutomationSpec> {
  const spec: Partial<AutomationSpec> = { name: automation.name, prompt: automation.prompt };
  const { target, trigger } = automation;
  if (target.kind === 'session') {
    spec.target = {
      kind: 'session',
      machine: target.machine,
      repo: target.repo,
      branch: target.branch,
      mode: target.mode,
      ...(target.agent ? { agent: target.agent } : {}),
      ...(target.precheck ? { precheck: target.precheck } : {}),
    };
  } else if (target.kind === 'continue') {
    spec.target = { kind: 'continue', session_id: target.session_id, mode: target.mode };
  } else if (target.kind === 'job') {
    spec.target = { kind: 'job', repo: target.repo, complexity: target.complexity };
  }
  if (trigger.kind === 'schedule') {
    spec.trigger = { kind: 'schedule', cron: trigger.cron, ...(trigger.grace_minutes !== null ? { grace_minutes: trigger.grace_minutes } : {}) };
  } else if (isGithubEvent(trigger.kind)) {
    const t = trigger as GithubTrigger;
    spec.trigger = { kind: t.kind, repo: t.repo, branch: t.branch, label: t.label, author_me: t.author_me };
  } else if (trigger.kind === 'check_failed') spec.trigger = { kind: 'check_failed', repo: trigger.repo, check: trigger.check };
  else if (trigger.kind === 'issue_labeled') spec.trigger = { kind: 'issue_labeled', repo: trigger.repo, label: trigger.label };
  else if (trigger.kind === 'webhook') spec.trigger = { kind: 'webhook' };
  return spec;
}

/** The parts of `next` that differ from `before`: what a change sends. */
export function changedParts(before: Partial<AutomationSpec>, next: AutomationSpec): Partial<AutomationSpec> {
  const change: Partial<AutomationSpec> = {};
  if (before.name !== next.name) change.name = next.name;
  if (before.prompt !== next.prompt) change.prompt = next.prompt;
  if (JSON.stringify(before.target) !== JSON.stringify(next.target)) change.target = next.target;
  if (JSON.stringify(before.trigger) !== JSON.stringify(next.trigger)) change.trigger = next.trigger;
  return change;
}

/** The form's field a `422` names (`target.repo`, `trigger.cron`…), or null for the form as a whole. */
export type FormField = 'name' | 'prompt' | 'machine' | 'folder' | 'branch' | 'agent' | 'mode' | 'repo' | 'complexity' | 'cron' | 'triggerRepo' | 'check' | 'label';

export function fieldOf(field: string | undefined, targetKind: 'session' | 'continue' | 'job'): FormField | null {
  switch (field) {
    case 'name':
    case 'prompt':
    case 'mode':
    case 'agent':
    case 'complexity':
      return field;
    case 'target.mode':
      return 'mode';
    case 'target.machine':
      return 'machine';
    case 'target.repo':
      return targetKind === 'session' ? 'folder' : 'repo';
    case 'target.branch':
      return 'branch';
    case 'trigger.cron':
      return 'cron';
    case 'trigger.repo':
      return 'triggerRepo';
    case 'trigger.check':
      return 'check';
    case 'trigger.label':
      return 'label';
    default:
      return null;
  }
}

export function fieldText(field: FormField): string {
  const words = copy.form.field;
  return field === 'triggerRepo' ? words.repo : words[field];
}

// --- Errors ------------------------------------------------------------------------------

/** Refusals that no retry fixes on this browser: shown on screen, not only in a toast. */
export function trustRefusal(error: unknown): boolean {
  const code = serverCode(error);
  return code === 'untrusted_pairing' || code === 'no_passkey';
}

/** A refusal of §34 in plain words. */
export function automationErrorText(error: unknown, maxAutomations = 50): string {
  if (error instanceof PasskeyCancelled) return copy.error.passkeyCancelled;
  if (!isHubError(error)) return commonCopy.error.unknown;
  switch (serverCode(error)) {
    case 'untrusted_pairing':
      return copy.error.untrustedPairing;
    case 'no_passkey':
      return copy.error.noPasskey;
    case 'passkey_required':
      return copy.error.passkeyRequired;
    case 'too_many':
      return copy.error.tooMany(maxAutomations);
  }
  if (error.code === 'not_found') return copy.error.gone;
  if (error.code === 'invalid') return copy.error.invalid;
  return errorMessage(error);
}
