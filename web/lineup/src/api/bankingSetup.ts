/**
 * The bank connector's step-by-step setup (docs/hub-api.md §41.1): the server makes its own keys,
 * the user registers an application at Enable Banking with the certificate shown here, then
 * pastes its ID, which the server checks before keeping it. These routes answer with the feature
 * off. The private key never leaves the server; only its certificate does.
 */

import { queryOptions } from '@tanstack/react-query';
import { safeUrl } from './accounts';
import type { HubClient } from './client';
import { isHubError } from './errors';
import { language } from '../shared/i18n';

export interface BankingSetup {
  provider: string;
  /** False when the server's image lacks the banking part. */
  available: boolean;
  console_url: string | null;
  /** What to add to the application's redirect URLs; null without `PUBLIC_URL` on the server. */
  redirect_url: string | null;
  key_set: boolean;
  /** The PEM certificate to upload when registering the application. */
  certificate: string | null;
  store_key_set: boolean;
  app_id: string | null;
  /** The connector runs now. */
  running: boolean;
}

export interface BankingApplication {
  name: string | null;
  environment: 'production' | 'sandbox' | string | null;
  /** False while a production application waits for "Activate by linking accounts". */
  active: boolean;
  /** Whether the application lists this server's redirect URL. */
  redirect_ok: boolean;
}

type Raw = Record<string, unknown>;

const isObject = (value: unknown): value is Raw => typeof value === 'object' && value !== null && !Array.isArray(value);
const textOrNull = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null);

export function readBankingSetup(value: unknown): BankingSetup {
  const raw = isObject(value) ? value : {};
  return {
    provider: textOrNull(raw.provider) ?? 'enable_banking',
    available: raw.available !== false,
    console_url: safeUrl(raw.console_url),
    redirect_url: textOrNull(raw.redirect_url),
    key_set: raw.key_set === true,
    certificate: textOrNull(raw.certificate),
    store_key_set: raw.store_key_set === true,
    app_id: textOrNull(raw.app_id),
    running: raw.running === true,
  };
}

export function readBankingApplication(value: unknown): BankingApplication {
  const raw = isObject(value) ? value : {};
  return {
    name: textOrNull(raw.name),
    environment: textOrNull(raw.environment),
    active: raw.active === true,
    redirect_ok: raw.redirect_ok === true,
  };
}

const SETUP_PATH = '/features/banking/setup';

export function bankingSetupQuery(client: HubClient, following = false) {
  return queryOptions({
    queryKey: ['banking-setup'] as const,
    queryFn: async () => readBankingSetup(((await client.request<unknown>(SETUP_PATH, { etag: false })) as Raw | undefined)?.setup),
    retry: false,
    // While the server restarts, read again until the connector runs.
    refetchInterval: following ? 3000 : false,
  });
}

/** Makes what is missing of the server's keys; a key already set is kept (idempotent). */
export async function makeBankingKeys(client: HubClient): Promise<BankingSetup> {
  const answer = await client.request<unknown>(`${SETUP_PATH}/keys`, { method: 'POST', query: { lang: language() }, body: {} });
  return readBankingSetup(isObject(answer) ? answer.setup : null);
}

/** Asks Enable Banking for the application, signed with the server's key; kept only when it answers. */
export async function checkBankingApplication(
  client: HubClient,
  appId: string,
): Promise<{ setup: BankingSetup; application: BankingApplication }> {
  const answer = await client.request<unknown>(SETUP_PATH, { method: 'PUT', query: { lang: language() }, body: { app_id: appId } });
  const raw = isObject(answer) ? answer : {};
  return { setup: readBankingSetup(raw.setup), application: readBankingApplication(raw.application) };
}

/** The hub's own code of a refusal (`app_rejected`, `no_key`…), which the client may not know. */
export function setupErrorCode(error: unknown): string | null {
  if (!isHubError(error)) return null;
  return typeof error.body?.code === 'string' ? error.body.code : error.code;
}

/** A refusal the hub words itself in the four languages (`words`), in the app's language. */
export function localizedWords(error: unknown): string | null {
  if (!isHubError(error) || !isObject(error.body?.words)) return null;
  const words = error.body.words as Raw;
  return textOrNull(words[language()]) ?? textOrNull(words.en);
}

/** A `data:` address for the certificate, so a link downloads it with no script. */
export function certificateHref(pem: string): string {
  return `data:application/x-pem-file;charset=utf-8,${encodeURIComponent(pem)}`;
}

export const CERTIFICATE_FILE = 'lineup-banking.crt';
