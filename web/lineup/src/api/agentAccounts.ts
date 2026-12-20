/**
 * A computer's accounts per agent (`computers_accounts`, docs/hub-api.md §8.27): `GET
 * /sessions/computers/{machine}/agent-accounts`, a request to read them again and a switch of the
 * account the next runs use (a trusted app only). Read defensively: a field a hub leaves out reads
 * as unknown, never as a failure. The hub never sends a path, an email or a token: an id, the
 * label the user gave the account and whether it is signed in.
 */

import type { HubClient } from './client';

const RUNNER = ['ready', 'needs_update', 'offline', 'none'] as const;
export type AccountsRunner = (typeof RUNNER)[number];
const REQUEST = ['queued', 'sent', 'done', 'failed', 'refused', 'expired'] as const;
export type AccountRequestState = (typeof REQUEST)[number];
const EVENT_KINDS = ['auto_switch', 'no_account', 'other'] as const;
export type AccountEventKind = (typeof EVENT_KINDS)[number];

export interface AgentAccount {
  id: string;
  /** The label the user chose; null for the computer's own account. */
  label: string | null;
  active: boolean;
  /** Yes, no, or null when the agent could not say. */
  signed_in: boolean | null;
  /** Until when a limit the agent reported holds the account, if one does. */
  limited_until: string | null;
}

export interface AgentAccountsOfAgent {
  agent: string;
  accounts: AgentAccount[];
}

export interface AccountEvent {
  at: string;
  kind: AccountEventKind;
  agent: string | null;
  from: string | null;
  to: string | null;
  resets_at: string | null;
}

export interface AccountRequest {
  id: string;
  kind: string;
  target: string | null;
  state: AccountRequestState;
  code: string | null;
}

export interface AgentAccounts {
  machine: string;
  runner: AccountsRunner;
  reported_at: string | null;
  /** The computer's own switch for moving to the next account at a limit; null before a report. */
  auto: boolean | null;
  agents: AgentAccountsOfAgent[];
  events: AccountEvent[];
  requests: AccountRequest[];
}

const obj = (value: unknown): Record<string, unknown> => (value && typeof value === 'object' ? (value as Record<string, unknown>) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);

function pick<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

function readAccount(raw: unknown): AgentAccount | null {
  const a = obj(raw);
  const id = str(a.id);
  if (!id) return null;
  return {
    id,
    label: str(a.label),
    active: a.active === true,
    signed_in: typeof a.signed_in === 'boolean' ? a.signed_in : null,
    limited_until: str(a.limited_until),
  };
}

function readEvent(raw: unknown): AccountEvent | null {
  const e = obj(raw);
  const at = str(e.at);
  if (!at) return null;
  return {
    at,
    kind: pick(e.kind, EVENT_KINDS, 'other'),
    agent: str(e.agent),
    from: str(e.from),
    to: str(e.to),
    resets_at: str(e.resets_at),
  };
}

export function readAccountRequest(raw: unknown): AccountRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return { id, kind: str(r.kind) ?? 'scan', target: str(r.target), state: pick(r.state, REQUEST, 'failed'), code: str(r.code) };
}

export function readAgentAccounts(raw: unknown): AgentAccounts {
  const v = obj(raw);
  return {
    machine: str(v.machine) ?? '',
    runner: pick(v.runner, RUNNER, 'none'),
    reported_at: str(v.reported_at),
    auto: typeof v.auto === 'boolean' ? v.auto : null,
    agents: list(v.agents).flatMap((item) => {
      const a = obj(item);
      const agent = str(a.agent);
      const accounts = list(a.accounts).map(readAccount).filter((x): x is AgentAccount => x !== null);
      return agent && accounts.length > 0 ? [{ agent, accounts }] : [];
    }),
    events: list(v.events).map(readEvent).filter((e): e is AccountEvent => e !== null),
    requests: list(v.requests).map(readAccountRequest).filter((r): r is AccountRequest => r !== null),
  };
}

const base = (machine: string) => `/sessions/computers/${encodeURIComponent(machine)}/agent-accounts`;

export async function getAgentAccounts(client: HubClient, machine: string, signal?: AbortSignal): Promise<AgentAccounts> {
  return readAgentAccounts(await client.request<unknown>(base(machine), { signal }));
}

/** Asks the runner to look at its accounts again, each agent's own sign-in status included. */
export async function refreshAgentAccounts(client: HubClient, machine: string): Promise<AccountRequest | null> {
  return readAccountRequest(obj(await client.request<unknown>(`${base(machine)}/refresh`, { method: 'POST', body: {} })).request);
}

/** Makes an account the one the next runs of an agent use: a trusted app only. A running session is not touched. */
export async function switchAgentAccount(client: HubClient, machine: string, agent: string, account: string): Promise<AccountRequest | null> {
  const answer = await client.request<unknown>(`${base(machine)}/switch`, { method: 'POST', body: { agent, account } });
  return readAccountRequest(obj(answer).request);
}
