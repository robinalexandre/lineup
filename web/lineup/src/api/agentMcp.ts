/**
 * A computer's MCP servers and skills (`computers_mcp`, docs/hub-api.md §8.23): `GET
 * /sessions/computers/{machine}/agent-mcp`, a request to read the agents' files again and an off
 * switch for the runs the app starts (a trusted app only). Read defensively: a field a hub leaves
 * out reads as unknown, never as a failure. The hub never sends a command, an address or a path.
 */

import type { HubClient } from './client';

const RUNNER = ['ready', 'needs_update', 'offline', 'none'] as const;
export type McpRunner = (typeof RUNNER)[number];
const REQUEST = ['queued', 'sent', 'done', 'failed', 'refused', 'expired'] as const;
export type McpRequestState = (typeof REQUEST)[number];
const SCOPES = ['user', 'project', 'plugin'] as const;
export type McpScope = (typeof SCOPES)[number];
export type McpHealth = 'ok' | 'missing_program' | 'unknown';

export interface McpServer {
  agent: string;
  name: string;
  scope: McpScope;
  /** The allowed folder's id, for a project server. */
  folder: string | null;
  /** The kind of file it comes from, never an absolute path. */
  origin: string | null;
  transport: string | null;
  health: McpHealth;
  off: boolean;
  /** The last real check of this server, asked from this app or another: one word and when. */
  checked: { state: McpChecked; at: string | null } | null;
}

export type McpChecked = 'ok' | 'sign_in' | 'failed' | 'unknown';

export interface McpSkill {
  agent: string;
  name: string;
  scope: McpScope;
  folder: string | null;
  origin: string | null;
}

export interface McpRequest {
  id: string;
  kind: string;
  target: string | null;
  state: McpRequestState;
  code: string | null;
  /** The word a finished check came back with. */
  health: McpChecked | null;
}

export interface AgentMcp {
  machine: string;
  runner: McpRunner;
  /** The computer's own switch for turning a server off from the app. */
  allow: 'on' | 'off' | null;
  /** The computer's own switch for starting a server to check it (runner 1.23). */
  probe: 'on' | 'off' | null;
  reported_at: string | null;
  servers: McpServer[];
  skills: McpSkill[];
  truncated: boolean;
  requests: McpRequest[];
}

/** What a run's rights page says it loaded (`rights.mcp`, runner 1.22). */
export interface RightsMcp {
  servers: { name: string; scope: McpScope; origin: string | null; off: boolean }[];
  skills: { name: string; scope: McpScope; origin: string | null }[];
  truncated: boolean;
}

const obj = (value: unknown): Record<string, unknown> => (value && typeof value === 'object' ? (value as Record<string, unknown>) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const str = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);

function pick<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

function readServer(raw: unknown): McpServer | null {
  const s = obj(raw);
  const agent = str(s.agent);
  const name = str(s.name);
  if (!agent || !name) return null;
  return {
    agent,
    name,
    scope: pick(s.scope, SCOPES, 'user'),
    folder: str(s.folder),
    origin: str(s.origin),
    transport: str(s.transport),
    health: pick(s.health, ['ok', 'missing_program', 'unknown'] as const, 'unknown'),
    off: s.off === true,
    checked: readChecked(s.checked),
  };
}

const CHECKED = ['ok', 'sign_in', 'failed', 'unknown'] as const;

function readChecked(raw: unknown): McpServer['checked'] {
  const c = obj(raw);
  const state = pick(c.state, CHECKED, 'unknown');
  return typeof c.state === 'string' ? { state, at: str(c.at) } : null;
}

function readSkill(raw: unknown): McpSkill | null {
  const s = obj(raw);
  const agent = str(s.agent);
  const name = str(s.name);
  if (!agent || !name) return null;
  return { agent, name, scope: pick(s.scope, SCOPES, 'user'), folder: str(s.folder), origin: str(s.origin) };
}

export function readMcpRequest(raw: unknown): McpRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return {
    id,
    kind: str(r.kind) ?? 'scan',
    target: str(r.target),
    state: pick(r.state, REQUEST, 'failed'),
    code: str(r.code),
    health: typeof r.health === 'string' ? pick(r.health, CHECKED, 'unknown') : null,
  };
}

export function readAgentMcp(raw: unknown): AgentMcp {
  const v = obj(raw);
  return {
    machine: str(v.machine) ?? '',
    runner: pick(v.runner, RUNNER, 'none'),
    allow: v.allow === 'on' || v.allow === 'off' ? v.allow : null,
    probe: v.probe === 'on' || v.probe === 'off' ? v.probe : null,
    reported_at: str(v.reported_at),
    servers: list(v.servers).map(readServer).filter((s): s is McpServer => s !== null),
    skills: list(v.skills).map(readSkill).filter((s): s is McpSkill => s !== null),
    truncated: v.truncated === true,
    requests: list(v.requests).map(readMcpRequest).filter((r): r is McpRequest => r !== null),
  };
}

/** The rights page's section; null from a runner older than 1.22. */
export function readRightsMcp(raw: unknown): RightsMcp | null {
  if (!raw || typeof raw !== 'object') return null;
  const v = obj(raw);
  const servers = list(v.servers).flatMap((item) => {
    const s = obj(item);
    const name = str(s.name);
    return name ? [{ name, scope: pick(s.scope, SCOPES, 'user'), origin: str(s.origin), off: s.off === true }] : [];
  });
  const skills = list(v.skills).flatMap((item) => {
    const s = obj(item);
    const name = str(s.name);
    return name ? [{ name, scope: pick(s.scope, SCOPES, 'user'), origin: str(s.origin) }] : [];
  });
  return { servers, skills, truncated: v.truncated === true };
}

const base = (machine: string) => `/sessions/computers/${encodeURIComponent(machine)}/agent-mcp`;

export async function getAgentMcp(client: HubClient, machine: string, signal?: AbortSignal): Promise<AgentMcp> {
  return readAgentMcp(await client.request<unknown>(base(machine), { signal }));
}

/** Asks the runner to read the agents' files again. */
export async function refreshAgentMcp(client: HubClient, machine: string): Promise<McpRequest | null> {
  return readMcpRequest(obj(await client.request<unknown>(`${base(machine)}/refresh`, { method: 'POST', body: {} })).request);
}

/**
 * Starts one listed server on its computer for a few seconds to check it: a trusted app only, and
 * only when that computer allowed it. The hub answers with a request to read until it is done.
 */
export async function checkMcpServer(client: HubClient, machine: string, server: { agent: string; name: string; folder: string | null }): Promise<McpRequest | null> {
  const body = { agent: server.agent, name: server.name, ...(server.folder ? { folder: server.folder } : {}) };
  return readMcpRequest(obj(await client.request<unknown>(`${base(machine)}/health`, { method: 'POST', body })).request);
}

/** Turns a server off (or on again) for the runs the app starts: a trusted app only. */
export async function setMcpServerOff(client: HubClient, machine: string, agent: string, name: string, off: boolean): Promise<McpRequest | null> {
  const answer = await client.request<unknown>(`${base(machine)}/servers`, { method: 'POST', body: { agent, name, off } });
  return readMcpRequest(obj(answer).request);
}
