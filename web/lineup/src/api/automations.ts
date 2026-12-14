/**
 * Automations (docs/hub-api.md §34): a prompt of the user's, sent on a schedule or when something
 * happens, to a coding session on one of their computers or to a coding job. Every answer is read
 * leniently: an unknown field is skipped, an unknown kind or state is kept by its name, and one
 * automation the app cannot read never hides the others.
 */

import type { HubClient } from './client';
import type { Instant } from './types';

export type TargetKind = 'session' | 'job';
export type TriggerKind = 'schedule' | 'check_failed' | 'issue_labeled' | 'webhook';
export type RunCause = 'schedule' | 'event' | 'webhook' | 'manual' | (string & {});
export type RunStatus = 'started' | 'refused' | 'skipped' | (string & {});

export const TARGET_KINDS: readonly TargetKind[] = ['session', 'job'];
export const TRIGGER_KINDS: readonly TriggerKind[] = ['schedule', 'check_failed', 'issue_labeled', 'webhook'];

export interface SessionTarget {
  kind: 'session';
  machine: string;
  /** One of the folders the computer offers (`GET /sessions/remote`). */
  repo: string;
  branch: string | null;
  mode: string;
}

export interface JobTarget {
  kind: 'job';
  /** `owner/name`. */
  repo: string;
  complexity: string;
}

/** A target of a newer hub, kept by its name. */
export interface OtherTarget {
  kind: 'other';
  name: string;
}

export type Target = SessionTarget | JobTarget | OtherTarget;

export interface ScheduleTrigger {
  kind: 'schedule';
  cron: string;
  /** Null while the automation is off or no scheduler runs on the hub. */
  next_at: Instant | null;
}

export interface CheckFailedTrigger {
  kind: 'check_failed';
  repo: string;
  check: string | null;
}

export interface IssueLabeledTrigger {
  kind: 'issue_labeled';
  repo: string;
  label: string;
}

export interface WebhookTrigger {
  kind: 'webhook';
  url: string | null;
}

export interface OtherTrigger {
  kind: 'other';
  name: string;
}

export type Trigger = ScheduleTrigger | CheckFailedTrigger | IssueLabeledTrigger | WebhookTrigger | OtherTrigger;

export interface RunEvent {
  kind: string;
  repo: string | null;
  number: number | null;
  check: string | null;
  label: string | null;
  branch: string | null;
}

export interface RunResult {
  /** A session's, a job's, or `refused`, `skipped`, `unknown`. */
  state: string;
  session_id: string | null;
  held: string | null;
  detail: string | null;
  job: string | null;
  pull_request: string | null;
}

export interface Run {
  id: string;
  at: Instant | null;
  cause: RunCause;
  /** Started by an event: a session runs in `default` mode whatever the automation says. */
  tainted: boolean;
  event: RunEvent | null;
  status: RunStatus;
  code: string | null;
  detail: string | null;
  mode: string | null;
  result: RunResult;
}

export interface Automation {
  id: string;
  name: string;
  prompt: string;
  enabled: boolean;
  target: Target;
  trigger: Trigger;
  created_at: Instant | null;
  updated_at: Instant | null;
  enabled_at: Instant | null;
  last_run: Run | null;
}

export interface AutomationLimits {
  automations: number;
  name: number;
  prompt: number;
  runs_per_hour: number;
}

export interface AutomationList {
  automations: Automation[];
  /** False: the hub cannot run it now (no runner, no coding jobs…); offered disabled. */
  targets: Record<TargetKind, boolean>;
  triggers: Record<TriggerKind, boolean>;
  /** The server's time zone, where a schedule's hours are read. */
  timezone: string | null;
  session_modes: string[];
  /** The mode a new session target starts on; null from a server that names none. */
  default_session_mode: string | null;
  complexities: string[];
  limits: AutomationLimits;
}

export interface AutomationDetail {
  automation: Automation;
  runs: Run[];
}

/** What creating or changing one sends; a change sends only what changed. */
export interface AutomationSpec {
  name: string;
  prompt: string;
  target: { kind: 'session'; machine: string; repo: string; branch: string | null; mode: string } | { kind: 'job'; repo: string; complexity: string };
  trigger:
    | { kind: 'schedule'; cron: string }
    | { kind: 'check_failed'; repo: string; check: string | null }
    | { kind: 'issue_labeled'; repo: string; label: string }
    | { kind: 'webhook' };
}

export interface SavedAutomation {
  automation: Automation;
  /** Only once, for a webhook trigger that was just made: never shown again. */
  webhook_secret: string | null;
}

// --- Lenient readers ---------------------------------------------------------------------

type Raw = Record<string, unknown>;

const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const strings = (value: unknown): string[] => list(value).filter((item): item is string => typeof item === 'string');
const num = (value: unknown, fallback: number): number =>
  typeof value === 'number' && Number.isFinite(value) ? value : fallback;
/** A switch the hub left out reads as on: an older or a partial answer never hides a choice. */
const flag = (value: unknown): boolean => value !== false;

export function readTarget(raw: unknown): Target {
  const t = obj(raw);
  if (t.kind === 'session') {
    return { kind: 'session', machine: str(t.machine) ?? '', repo: str(t.repo) ?? '', branch: str(t.branch) || null, mode: str(t.mode) ?? 'default' };
  }
  if (t.kind === 'job') return { kind: 'job', repo: str(t.repo) ?? '', complexity: str(t.complexity) ?? 'normal' };
  return { kind: 'other', name: str(t.kind) ?? '' };
}

export function readTrigger(raw: unknown): Trigger {
  const t = obj(raw);
  switch (t.kind) {
    case 'schedule':
      return { kind: 'schedule', cron: str(t.cron) ?? '', next_at: str(t.next_at) };
    case 'check_failed':
      return { kind: 'check_failed', repo: str(t.repo) ?? '', check: str(t.check) || null };
    case 'issue_labeled':
      return { kind: 'issue_labeled', repo: str(t.repo) ?? '', label: str(t.label) ?? '' };
    case 'webhook':
      return { kind: 'webhook', url: str(t.url) };
    default:
      return { kind: 'other', name: str(t.kind) ?? '' };
  }
}

function readEvent(raw: unknown): RunEvent | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const e = obj(raw);
  return {
    kind: str(e.kind) ?? '',
    repo: str(e.repo),
    number: typeof e.number === 'number' && Number.isInteger(e.number) ? e.number : null,
    check: str(e.check),
    label: str(e.label),
    branch: str(e.branch),
  };
}

export function readRun(raw: unknown): Run | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  const result = obj(r.result);
  return {
    id,
    at: str(r.at),
    cause: str(r.cause) ?? 'manual',
    tainted: r.tainted === true,
    event: readEvent(r.event),
    status: str(r.status) ?? 'started',
    code: str(r.code),
    detail: str(r.detail),
    mode: str(r.mode),
    result: {
      state: str(result.state) ?? 'unknown',
      session_id: str(result.session_id),
      held: str(result.held),
      detail: str(result.detail),
      job: str(result.job),
      pull_request: str(result.pull_request),
    },
  };
}

export function readAutomation(raw: unknown): Automation | null {
  const a = obj(raw);
  const id = str(a.id);
  if (!id) return null;
  return {
    id,
    name: str(a.name) ?? '',
    prompt: str(a.prompt) ?? '',
    enabled: a.enabled === true,
    target: readTarget(a.target),
    trigger: readTrigger(a.trigger),
    created_at: str(a.created_at),
    updated_at: str(a.updated_at),
    enabled_at: str(a.enabled_at),
    last_run: a.last_run ? readRun(a.last_run) : null,
  };
}

const automationsOf = (value: unknown): Automation[] =>
  list(value)
    .map(readAutomation)
    .filter((automation): automation is Automation => automation !== null);

const runsOf = (value: unknown): Run[] =>
  list(value)
    .map(readRun)
    .filter((run): run is Run => run !== null);

export function readAutomationList(raw: unknown): AutomationList {
  const a = obj(raw);
  const targets = obj(a.targets);
  const triggers = obj(a.triggers);
  const limits = obj(a.limits);
  const modes = strings(a.session_modes);
  const complexities = strings(a.complexities);
  return {
    automations: automationsOf(a.automations),
    targets: { session: flag(targets.session), job: flag(targets.job) },
    triggers: {
      schedule: flag(triggers.schedule),
      check_failed: flag(triggers.check_failed),
      issue_labeled: flag(triggers.issue_labeled),
      webhook: flag(triggers.webhook),
    },
    timezone: str(a.timezone),
    session_modes: modes.length > 0 ? modes : ['default', 'acceptEdits', 'plan'],
    default_session_mode: str(a.default_session_mode) ?? null,
    complexities: complexities.length > 0 ? complexities : ['simple', 'normal', 'complex'],
    limits: {
      automations: num(limits.automations, 50),
      name: num(limits.name, 80),
      prompt: num(limits.prompt, 8000),
      runs_per_hour: num(limits.runs_per_hour, 6),
    },
  };
}

export function readDetail(raw: unknown): AutomationDetail {
  const d = obj(raw);
  const automation = readAutomation(d.automation);
  if (!automation) throw new Error('The hub answered without an automation.');
  return { automation, runs: runsOf(d.runs) };
}

function readSaved(raw: unknown): SavedAutomation {
  const d = obj(raw);
  const automation = readAutomation(d.automation);
  if (!automation) throw new Error('The hub answered without an automation.');
  return { automation, webhook_secret: str(d.webhook_secret) };
}

// --- Calls -------------------------------------------------------------------------------

const enc = encodeURIComponent;
const one = (id: string) => `/automations/${enc(id)}`;

export async function getAutomations(client: HubClient, signal?: AbortSignal): Promise<AutomationList> {
  return readAutomationList(await client.request<unknown>('/automations', { signal }));
}

/** Created off: only `setAutomationEnabled(…, true)` turns it on. Needs a trusted device. */
export async function createAutomation(client: HubClient, spec: AutomationSpec, idempotencyKey: string): Promise<SavedAutomation> {
  return readSaved(await client.request<unknown>('/automations', { method: 'POST', body: spec, idempotencyKey }));
}

export async function getAutomation(client: HubClient, id: string, signal?: AbortSignal): Promise<AutomationDetail> {
  return readDetail(await client.request<unknown>(one(id), { signal }));
}

export async function getRuns(client: HubClient, id: string, signal?: AbortSignal): Promise<Run[]> {
  return runsOf(obj(await client.request<unknown>(`${one(id)}/runs`, { signal })).runs);
}

/** What is sent changes, the rest stays; on or off stays as it was. Needs a trusted device. */
export async function changeAutomation(client: HubClient, id: string, change: Partial<AutomationSpec>): Promise<SavedAutomation> {
  return readSaved(await client.request<unknown>(one(id), { method: 'PATCH', body: change }));
}

/** Any paired app pauses one; turning it on needs a trusted device. */
export async function setAutomationEnabled(client: HubClient, id: string, enabled: boolean): Promise<Automation> {
  const automation = readAutomation(obj(await client.request<unknown>(`${one(id)}/enabled`, { method: 'PUT', body: { enabled } })).automation);
  if (!automation) throw new Error('The hub answered without an automation.');
  return automation;
}

/** Gone with its runs; one gone already answers 204 too. */
export async function deleteAutomation(client: HubClient, id: string): Promise<void> {
  await client.request<void>(one(id), { method: 'DELETE' });
}

/** A run now (`cause: manual`), paused or not, never tainted. Needs a trusted device. */
export async function runAutomation(client: HubClient, id: string, idempotencyKey?: string): Promise<Run> {
  const run = readRun(obj(await client.request<unknown>(`${one(id)}/run`, { method: 'POST', body: {}, ...(idempotencyKey ? { idempotencyKey } : {}) })).run);
  if (!run) throw new Error('The hub answered without a run.');
  return run;
}

/** A new secret, shown this once; the old one stops working at once. Needs a trusted device. */
export async function newWebhookSecret(client: HubClient, id: string): Promise<string> {
  const secret = str(obj(await client.request<unknown>(`${one(id)}/webhook-secret`, { method: 'POST', body: {} })).webhook_secret);
  if (!secret) throw new Error('The hub answered without a secret.');
  return secret;
}
