/** Pairing and devices (docs/hub-api.md §2.2, §2.3). */

import type { HubClient } from './client';
import type { Instant } from './types';

export type Platform = 'ios' | 'macos' | 'windows' | 'linux';
/** `runner` from a hub with remote sessions (§8.4); a kind this app does not know reads as a computer's. */
export type DeviceKind = 'app' | 'uploader' | 'runner' | (string & {});

export interface Device {
  id: string;
  name: string;
  kind: DeviceKind;
  platform: Platform;
  machine: string | null;
  app_version: string | null;
  created_at: Instant;
  last_seen_at: Instant | null;
  revoked_at: Instant | null;
  paired_by: string | null;
  push?: { registered: boolean; environment: string | null };
  /** `web` when paired from a browser (§2.7); absent from an older hub. */
  client?: 'web' | 'native';
  /** Paired with a code from the assistant or a trusted iPhone or Mac. */
  trusted?: boolean;
  /** How many passkeys the device enrolled. */
  passkeys?: number;
  is_me?: boolean;
}

export interface PairRequest {
  code: string;
  /** 1 to 60 characters. */
  name?: string;
  platform: Platform;
  /** The computer's sync name (`windows`, `mac`), `null` for none. */
  machine?: string | null;
  app_version?: string;
  /** Always `web` here: a browser is a web device whatever it says (§2.7). */
  client?: 'web';
}

export interface PairResponse {
  device: Device;
  token: string;
}

/** `POST /devices/pair`: no token, rate limited; a wrong, used or expired code is a 404. */
export function pairDevice(client: HubClient, body: PairRequest): Promise<PairResponse> {
  return client.request<PairResponse>('/devices/pair', {
    method: 'POST',
    body,
    auth: false,
    idempotencyKey: false,
  });
}

/** `GET /devices/me`. */
export async function getMe(client: HubClient): Promise<Device> {
  return (await client.request<{ device: Device }>('/devices/me')).device;
}

export interface ComputerSetupRequest {
  /** `^[a-z0-9][a-z0-9._-]{0,39}$`. */
  machine: string;
  /** Lineup drives its sessions too: a trusted iPhone or Mac app only (`403 untrusted_pairing` from a browser). */
  drive?: boolean;
  folder?: string;
}

export interface ComputerSetup {
  /** Works once, until `expires_at`. */
  code: string;
  expires_at: Instant;
  machine: string;
  drive: boolean;
  folder: string | null;
  /** The line to paste in a terminal on the computer, written by the hub. */
  command: string;
  /** The same line without a code: it updates a computer already set up. */
  update_command: string;
}

/**
 * `POST /computers/setup` (feature `computers_setup`, §8.11): one code and the one command that sets a
 * computer up. `409 needs_https` when the hub is not reached over HTTPS.
 */
export function setupComputer(client: HubClient, body: ComputerSetupRequest): Promise<ComputerSetup> {
  return client.request<ComputerSetup>('/computers/setup', { method: 'POST', body, idempotencyKey: false });
}

/** `GET /devices`. */
export async function listDevices(client: HubClient): Promise<Device[]> {
  return (await client.request<{ devices: Device[] }>('/devices')).devices;
}

/** `DELETE /devices/{id}`: deleting oneself unpairs (the token stops working at once). */
export function revokeDevice(client: HubClient, id: string, cascade = false): Promise<void> {
  return client.request<void>(`/devices/${encodeURIComponent(id)}`, {
    method: 'DELETE',
    query: cascade ? { cascade: true } : undefined,
    idempotencyKey: false,
  });
}
