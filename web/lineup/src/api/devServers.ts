/**
 * A session's dev servers (docs/hub-api.md §8.15, feature `sessions_dev_servers`): the local ports
 * the programs started from its folder listen on, as its computer's runner reports them. Nothing
 * goes through the hub: `url` is the address the user set on that computer. Read leniently, one bad
 * item never costs the others.
 */

import { offers } from '../shared/assistant';
import type { HubClient } from './client';

export type DevServerStopState = 'queued' | 'sent' | 'done' | 'refused' | 'failed' | 'expired';

export interface DevServer {
  port: number;
  /** The program's name, never its arguments or path. */
  process: string | null;
  bind: 'local' | 'all';
  /** Where to open it; null when it cannot be opened from here (see `openBlocked`). */
  url: string | null;
  /** `no_address` (none set on the computer) or `local_only`; any other value reads as `no_address`. */
  openBlocked: 'no_address' | 'local_only' | null;
  stop: { state: string; code: string | null } | null;
}

export interface DevServers {
  servers: DevServer[];
}

/** The hub lists dev servers; absent from a hub that predates it. */
export function offersDevServers(): boolean {
  return offers('sessions_dev_servers');
}

const path = (sessionId: string, tail = '') => `/sessions/${encodeURIComponent(sessionId)}/dev-servers${tail}`;

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
}

/** Only a plain web address is ever opened. */
function webAddress(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  try {
    const url = new URL(value);
    return url.protocol === 'http:' || url.protocol === 'https:' ? url.href : null;
  } catch {
    return null;
  }
}

export function readDevServers(raw: unknown): DevServers {
  const list = record(raw).servers;
  const servers: DevServer[] = [];
  for (const item of Array.isArray(list) ? list : []) {
    const server = record(item);
    const port = server.port;
    if (typeof port !== 'number' || !Number.isInteger(port) || port < 1 || port > 65535) continue;
    const stop = record(server.stop);
    const url = webAddress(server.url);
    servers.push({
      port,
      process: typeof server.process === 'string' && server.process ? server.process : null,
      bind: server.bind === 'all' ? 'all' : 'local',
      url,
      openBlocked: url ? null : server.open_blocked === 'local_only' ? 'local_only' : 'no_address',
      stop: typeof stop.state === 'string' ? { state: stop.state, code: typeof stop.code === 'string' ? stop.code : null } : null,
    });
  }
  return { servers };
}

export async function getDevServers(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<DevServers> {
  return readDevServers(await client.request<unknown>(path(sessionId), { signal }));
}

/** A trusted device's (a browser does its live passkey check first); the runner ends the process and the next read says so. */
export async function stopDevServer(client: HubClient, sessionId: string, port: number): Promise<void> {
  await client.request<unknown>(path(sessionId, `/${port}/stop`), { method: 'POST', body: { confirmed: true }, idempotencyKey: false });
}

/** Whether a stop asked is still waiting for the computer. */
export function isStopping(server: DevServer): boolean {
  return server.stop?.state === 'queued' || server.stop?.state === 'sent';
}
