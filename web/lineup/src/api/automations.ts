/**
 * Automations (docs/hub-api.md §34): a prompt of the user's, sent on a schedule or when something
 * happens, to a coding session on one of their computers or to a coding job. Every answer is read
 * leniently: an unknown field is skipped, an unknown kind or state is kept by its name, and one
 * automation the app cannot read never hides the others.
 */

import type { HubClient } from './client';
import type { Instant } from './types';

export type TargetKind = 'session' | 'continue' | 'job';
/** The GitHub events a trigger may wait for, each with optional filters (§34). */
export const GITHUB_EVENTS = [
  'pr_opened',
  'pr_ready',
  'pr_merged',
  'pr_closed',
  'pr_conflicted',
  'check_passed',
  'review_submitted',
  'review_requested',
  'issue_opened',
  'issue_assigned',
  'issue_mentioned',
  'deployment_finished',
] as const;
export type GithubEvent = (typeof GITHUB_EVENTS)[number];
export type TriggerKind = 'schedule' | 'check_failed' | 'issue_labeled' | 'webhook' | GithubEvent;
export type RunCause = 'schedule' | 'event' | 'webhook' | 'manual' | (string & {});
export type RunStatus = 'started' | 'refused' | 'skipped' | (string & {});

export const TARGET_KINDS: readonly TargetKind[] = ['session', 'continue', 'job'];
export const TRIGGER_KINDS: readonly TriggerKind[] = ['schedule', 'check_failed', 'issue_labeled', 'webhook', ...GITHUB_EVENTS];

export const isGithubEvent = (kind: string): kind is GithubEvent => (GITHUB_EVENTS as readonly string[]).includes(kind);

export interface SessionTarget {
  kind: 'session';
  machine: string;
  /** One of the folders the computer offers (`GET /sessions/remote`). */
  repo: string;
  branch: string | null;
  mode: string;
  /** The coding agent; none leaves it to the computer (an older server says none). */
  agent?: string | null;
  /** A command the computer runs in the folder before a run; it skips the run when it fails. */
  precheck: string | null;
  /** What to accept on the computer for that command (its first digits). */
  precheck_digest: string | null;
}

/** A message into a session that exists, instead of a new one. */
export interface ContinueTarget {
  kind: 'continue';
  session_id: string;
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

export type Target = SessionTarget | ContinueTarget | JobTarget | OtherTarget;

export interface ScheduleTrigger {
  kind: 'schedule';
  cron: string;
  /** Minutes a missed time may still start late; null from a hub that has no such setting. */
  grace_minutes: number | null;
  /** Null while the automation is off or no scheduler runs on the hub. */
  next_at: Instant | null;
}

export interface GithubTrigger {
  kind: GithubEvent;
  repo: string | null;
  branch: string | null;
  label: string | null;
  author_me: boolean;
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

export type Trigger = ScheduleTrigger | CheckFailedTrigger | IssueLabeledTrigger | WebhookTrigger | GithubTrigger | OtherTrigger;

export interface RunEvent {
  kind: string;
  repo: string | null;
  number: number | null;
  check: string | null;
  label: string | null;
  branch: string | null;
  author: string | null;
  environment: string | null;
  result: string | null;
}

/** A run's tokens and what they would cost at the API's prices: an estimate. */
export interface RunUsage {
  tokens: number;
  cost_usd: number | null;
}

export interface RunResult {
  /** A session's, a job's, or `refused`, `skipped`, `skipped_precheck`, `unknown`. */
  state: string;
  session_id: string | null;
  held: string | null;
  detail: string | null;
  job: string | null;
  pull_request: string | null;
  usage: RunUsage | null;
  /** The end of the agent's last reply. */
  last_reply: string | null;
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
  /** Said when the run went without something it asked for (a runner too old for its precheck). */
  note: string | null;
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
  precheck: number;
  grace_minutes: number;
  default_grace_minutes: number;
}

/** A starting point for the form (§34 `templates`); the target is the user's to pick. */
export interface AutomationTemplate {
  id: string;
  name: string;
  prompt: string;
  cron: string;
}

export interface AutomationList {
  automations: Automation[];
  /** False: the hub cannot run it now (no runner, no coding jobs…); offered disabled. */
  targets: Record<TargetKind, boolean>;
  triggers: Record<TriggerKind, boolean>;
  /** What this hub adds (`triggers`, `precheck`, `continue`, `grace`, `templates`, `outcome`). */
  capabilities: string[];
  templates: AutomationTemplate[];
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
  target:
    | { kind: 'session'; machine: string; repo: string; branch: string | null; mode: string; agent?: string; precheck?: string | null }
    | { kind: 'continue'; session_id: string; mode: string }
    | { kind: 'job'; repo: string; complexity: string };
  trigger:
    | { kind: 'schedule'; cron: string; grace_minutes?: number }
    | { kind: 'check_failed'; repo: string; check: string | null }
    | { kind: 'issue_labeled'; repo: string; label: string }
    | { kind: 'webhook' }
    | { kind: GithubEvent; repo: string | null; branch: string | null; label: string | null; author_me: boolean };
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
    return {
      kind: 'session',
      machine: str(t.machine) ?? '',
      repo: str(t.repo) ?? '',
      branch: str(t.branch) || null,
      mode: str(t.mode) ?? 'default',
      agent: str(t.agent) || null,
      precheck: str(t.precheck) || null,
      precheck_digest: str(t.precheck_digest) || null,
    };
  }
  if (t.kind === 'continue') return { kind: 'continue', session_id: str(t.session_id) ?? '', mode: str(t.mode) ?? 'default' };
  if (t.kind === 'job') return { kind: 'job', repo: str(t.repo) ?? '', complexity: str(t.complexity) ?? 'normal' };
  return { kind: 'other', name: str(t.kind) ?? '' };
}

export function readTrigger(raw: unknown): Trigger {
  const t = obj(raw);
  if (typeof t.kind === 'string' && isGithubEvent(t.kind)) {
    return { kind: t.kind, repo: str(t.repo) || null, branch: str(t.branch) || null, label: str(t.label) || null, author_me: t.author_me === true };
  }
  switch (t.kind) {
    case 'schedule':
      return {
        kind: 'schedule',
        cron: str(t.cron) ?? '',
        grace_minutes: typeof t.grace_minutes === 'number' && Number.isInteger(t.grace_minutes) ? t.grace_minutes : null,
        next_at: str(t.next_at),
      };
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
    author: str(e.author),
    environment: str(e.environment),
    result: str(e.result),
  };
}

/** The tokens and the price estimate a run's session counted (`usage`, §8.3), or none. */
function readUsage(raw: unknown): RunUsage | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const u = obj(raw);
  const tokens = ['input_tokens', 'output_tokens', 'cache_read_tokens', 'cache_write_tokens'].reduce((sum, key) => sum + num(u[key], 0), 0);
  const cost = typeof u.cost_usd === 'number' && Number.isFinite(u.cost_usd) ? u.cost_usd : null;
  return { tokens, cost_usd: cost };
}

function readTemplate(raw: unknown): AutomationTemplate | null {
  const t = obj(raw);
  const id = str(t.id);
  const prompt = str(t.prompt);
  if (!id || !prompt) return null;
  return { id, name: str(t.name) ?? id, prompt, cron: str(obj(t.trigger).cron) ?? '0 3 * * *' };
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
    note: str(r.note),
    result: {
      state: str(result.state) ?? 'unknown',
      session_id: str(result.session_id),
      held: str(result.held),
      detail: str(result.detail),
      job: str(result.job),
      pull_request: str(result.pull_request),
      usage: readUsage(result.usage),
      last_reply: str(result.last_reply),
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
    targets: { session: flag(targets.session), continue: targets.continue === true, job: flag(targets.job) },
    // A GitHub event an older hub does not list is not offered (it would be refused).
    triggers: {
      schedule: flag(triggers.schedule),
      check_failed: flag(triggers.check_failed),
      issue_labeled: flag(triggers.issue_labeled),
      webhook: flag(triggers.webhook),
      ...Object.fromEntries(GITHUB_EVENTS.map((kind) => [kind, triggers[kind] === true])),
    } as Record<TriggerKind, boolean>,
    capabilities: strings(a.capabilities),
    templates: list(a.templates)
      .map(readTemplate)
      .filter((template): template is AutomationTemplate => template !== null),
    timezone: str(a.timezone),
    session_modes: modes.length > 0 ? modes : ['default', 'acceptEdits', 'plan'],
    default_session_mode: str(a.default_session_mode) ?? null,
    complexities: complexities.length > 0 ? complexities : ['simple', 'normal', 'complex'],
    limits: {
      automations: num(limits.automations, 50),
      name: num(limits.name, 80),
      prompt: num(limits.prompt, 8000),
      runs_per_hour: num(limits.runs_per_hour, 6),
      precheck: num(limits.precheck, 1000),
      grace_minutes: num(limits.grace_minutes, 1440),
      default_grace_minutes: num(limits.default_grace_minutes, 15),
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
