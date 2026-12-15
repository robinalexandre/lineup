/**
 * A computer's agent programs (`computers_clis`, docs/hub-api.md §8.14): `GET
 * /sessions/computers/{machine}/agent-clis`, a request to look again, to run the computer's checks
 * or to read its connection log, and an update that needs a trusted app. Everything is read
 * defensively: a field a hub leaves out reads as unknown, never as a failure.
 */

import type { HubClient } from './client';

export const CLI_RUNNER = ['ready', 'needs_update', 'offline', 'none'] as const;
export type CliRunner = (typeof CLI_RUNNER)[number];
const REQUEST = ['queued', 'sent', 'done', 'failed', 'refused', 'expired'] as const;
export type CliRequestState = (typeof REQUEST)[number];
export type CheckStatus = 'ok' | 'warn' | 'fail';

export interface AgentCli {
  id: string;
  installed: boolean;
  version: string | null;
  latest: string | null;
  /** True when a newer release exists, null when it cannot be told. */
  outdated: boolean | null;
  /** Yes or no only; null when the program could not say. */
  signed_in: boolean | null;
  can_update: boolean;
  supports: string[];
}

export interface DoctorCheck {
  id: string;
  status: CheckStatus;
  subject: string | null;
  value: number | null;
}

export interface CliRequest {
  id: string;
  kind: string;
  target: string | null;
  state: CliRequestState;
  code: string | null;
  detail: string | null;
}

export interface AgentClis {
  machine: string;
  runner: CliRunner;
  /** The computer's own switches for an update from the app and the daily one. */
  update: 'on' | 'off' | null;
  auto: 'on' | 'off' | null;
  reported_at: string | null;
  clis: AgentCli[];
  checked_at: string | null;
  checks: DoctorCheck[];
  logged_at: string | null;
  log: string[];
  requests: CliRequest[];
}

const obj = (value: unknown): Record<string, unknown> => (value && typeof value === 'object' ? (value as Record<string, unknown>) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);
const flag = (value: unknown): boolean | null => (typeof value === 'boolean' ? value : null);

function pick<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

function readCli(raw: unknown): AgentCli | null {
  const c = obj(raw);
  const id = str(c.id);
  if (!id) return null;
  return {
    id,
    installed: c.installed === true,
    version: str(c.version),
    latest: str(c.latest),
    outdated: flag(c.outdated),
    signed_in: flag(c.signed_in),
    can_update: c.can_update === true,
    supports: list(c.supports).filter((s): s is string => typeof s === 'string'),
  };
}

function readCheck(raw: unknown): DoctorCheck | null {
  const c = obj(raw);
  const id = str(c.id);
  if (!id) return null;
  return {
    id,
    status: pick(c.status, ['ok', 'warn', 'fail'] as const, 'warn'),
    subject: str(c.subject),
    value: typeof c.value === 'number' ? c.value : null,
  };
}

export function readRequest(raw: unknown): CliRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return { id, kind: str(r.kind) ?? 'scan', target: str(r.target), state: pick(r.state, REQUEST, 'failed'), code: str(r.code), detail: str(r.detail) };
}

export function readAgentClis(raw: unknown): AgentClis {
  const v = obj(raw);
  return {
    machine: str(v.machine) ?? '',
    runner: pick(v.runner, CLI_RUNNER, 'none'),
    update: v.update === 'on' || v.update === 'off' ? v.update : null,
    auto: v.auto === 'on' || v.auto === 'off' ? v.auto : null,
    reported_at: str(v.reported_at),
    clis: list(v.clis).map(readCli).filter((c): c is AgentCli => c !== null),
    checked_at: str(v.checked_at),
    checks: list(v.checks).map(readCheck).filter((c): c is DoctorCheck => c !== null),
    logged_at: str(v.logged_at),
    log: list(v.log).filter((l): l is string => typeof l === 'string'),
    requests: list(v.requests).map(readRequest).filter((r): r is CliRequest => r !== null),
  };
}

const enc = encodeURIComponent;
const base = (machine: string) => `/sessions/computers/${enc(machine)}/agent-clis`;

export async function getAgentClis(client: HubClient, machine: string, signal?: AbortSignal): Promise<AgentClis> {
  return readAgentClis(await client.request<unknown>(base(machine), { signal }));
}

async function started(answer: Promise<unknown>): Promise<CliRequest | null> {
  return readRequest(obj(await answer).request);
}

/** Asks the runner to look at its agents' programs again. */
export function refreshAgentClis(client: HubClient, machine: string): Promise<CliRequest | null> {
  return started(client.request<unknown>(`${base(machine)}/refresh`, { method: 'POST', body: {} }));
}

/** Runs the computer's checks (git, disk, sign-in, tools, setup script). */
export function runDoctor(client: HubClient, machine: string): Promise<CliRequest | null> {
  return started(client.request<unknown>(`${base(machine)}/doctor`, { method: 'POST', body: {} }));
}

/** Reads the runner's redacted connection log. */
export function readConnectionLog(client: HubClient, machine: string): Promise<CliRequest | null> {
  return started(client.request<unknown>(`${base(machine)}/log`, { method: 'POST', body: {} }));
}

/** Runs the agent's own update command: a trusted app only, on a computer that allows it. */
export function updateAgentCli(client: HubClient, machine: string, agent: string): Promise<CliRequest | null> {
  return started(client.request<unknown>(`${base(machine)}/${enc(agent)}/update`, { method: 'POST', body: { confirmed: true } }));
}
