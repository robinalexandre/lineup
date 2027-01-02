/**
 * Payments set up step by step (docs/hub-api.md §45.1), with the feature off: the server makes
 * the key that encrypts the card, and keeps the user's validation code once a first code proved
 * their authenticator app holds it. The secret comes once, in the answer that starts that step,
 * and lives in the screen's state only.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export interface PaymentsSetup {
  /** False when the server's image cannot encrypt a card. */
  available: boolean;
  /** The remote browser is set up on the server. */
  browser_set: boolean;
  key_set: boolean;
  /** A validation code is set up: it is changed on the server only. */
  code_set: boolean;
  /** Payments run now, with a code to ask for. */
  running: boolean;
}

export interface CodeEnrollment {
  /** `otpauth://totp/…`, which an authenticator app opens; null when it is anything else. */
  uri: string | null;
  secret: string;
  /** The QR code's rows, `1` for a dark module, without its quiet zone. */
  qr: string[];
}

type Raw = Record<string, unknown>;

const isObject = (value: unknown): value is Raw => typeof value === 'object' && value !== null && !Array.isArray(value);

export function readPaymentsSetup(value: unknown): PaymentsSetup {
  const raw = isObject(value) && isObject(value.setup) ? value.setup : {};
  return {
    available: raw.available !== false,
    browser_set: raw.browser_set === true,
    key_set: raw.key_set === true,
    code_set: raw.code_set === true,
    running: raw.running === true,
  };
}

export function readEnrollment(value: unknown): CodeEnrollment {
  const raw = isObject(value) && isObject(value.enrollment) ? value.enrollment : {};
  const rows = Array.isArray(raw.qr) ? raw.qr.filter((row): row is string => typeof row === 'string') : [];
  return {
    uri: typeof raw.uri === 'string' && raw.uri.startsWith('otpauth://totp/') ? raw.uri : null,
    secret: typeof raw.secret === 'string' ? raw.secret : '',
    qr: rows.length > 0 && rows.every((row) => row.length === rows.length && /^[01]+$/.test(row)) ? rows : [],
  };
}

const SETUP_PATH = '/features/payments/setup';

export function paymentsSetupQuery(client: HubClient, following = false) {
  return queryOptions({
    queryKey: ['payments-setup'] as const,
    queryFn: async () => readPaymentsSetup(await client.request<unknown>(SETUP_PATH, { etag: false })),
    retry: false,
    // While the server restarts, read again until payments run.
    refetchInterval: following ? 3000 : false,
  });
}

/** Makes the card's key when none is set; one already there is kept. */
export async function makePaymentsKey(client: HubClient): Promise<PaymentsSetup> {
  return readPaymentsSetup(await client.request<unknown>(`${SETUP_PATH}/key`, { method: 'POST', body: {}, idempotencyKey: false }));
}

/** A new secret for the authenticator app; asking again gives another one. */
export async function startCode(client: HubClient): Promise<CodeEnrollment> {
  return readEnrollment(await client.request<unknown>(`${SETUP_PATH}/code`, { method: 'POST', body: {}, idempotencyKey: false }));
}

/** Keeps that secret, once the authenticator app gave its first code. */
export async function confirmCode(client: HubClient, code: string): Promise<PaymentsSetup> {
  return readPaymentsSetup(await client.request<unknown>(`${SETUP_PATH}/code`, { method: 'PUT', body: { code }, idempotencyKey: false }));
}
