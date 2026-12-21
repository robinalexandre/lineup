/**
 * The Bank accounts screen (docs/hub-api.md §41, `hub_banking.py`): the user's banks connected
 * with their consent through a read-only PSD2 aggregator, their accounts and last known
 * balances, and the standing alerts set through the assistant.
 *
 * Nothing secret ever reaches the app: no session, no full IBAN (only its last four digits).
 * Answers are read leniently: an unknown field is skipped, an unknown value falls back, and one
 * odd connection never hides the others.
 */

import { queryOptions } from '@tanstack/react-query';
import { safeUrl } from './accounts';
import type { HubClient } from './client';
import { localValue } from '../shared/localValue';

export type PsuType = 'personal' | 'business';
export type ConnectionStatus = 'authorized' | 'expired' | 'revoked' | string;
export type BankFlowStatus = 'waiting' | 'done' | 'declined' | 'failed' | 'expired';
export type AlertKind = 'balance_below' | 'balance_above' | 'incoming_transfer' | 'expense_above';
export const ALERT_KINDS: readonly AlertKind[] = ['balance_below', 'balance_above', 'incoming_transfer', 'expense_above'];

export interface Bank {
  name: string;
  country: string;
  logo: string | null;
  psu_types: PsuType[];
  max_consent_days: number | null;
  beta: boolean;
}

export interface Balance {
  amount: number;
  currency: string | null;
  kind: string | null;
  at: string | null;
  /** When the hub read it; null from an older hub. */
  read_at: string | null;
}

export interface BankAccount {
  id: string;
  name: string;
  iban_tail: string | null;
  currency: string | null;
  product: string | null;
  kind: string | null;
  balance: Balance | null;
}

export interface Connection {
  id: string;
  provider: string;
  bank: string;
  country: string;
  /** Null for a connection made before the hub kept it: listed with the personal ones. */
  psu_type: PsuType | null;
  status: ConnectionStatus;
  valid_until: string | null;
  days_left: number;
  expiring_soon: boolean;
  created_at: string | null;
  accounts: BankAccount[];
}

export interface BankFlow {
  id: string;
  bank: string;
  country: string;
  status: BankFlowStatus;
  expires_at: string | null;
  authorize_url: string | null;
  connection: Connection | null;
  error: string | null;
}

export interface BankAlert {
  id: string;
  kind: AlertKind | string;
  amount: number | null;
  /** The one the accounts it watches share, when they do. */
  currency: string | null;
  account_id: string | null;
  account: string | null;
  match: string | null;
  created_at: string | null;
  muted: boolean;
  fired: number;
  last_fired: string | null;
}

export interface BankingList {
  provider: string;
  consent_days: number | null;
  callback_url: string | null;
  connections: Connection[];
  alerts: BankAlert[];
  last_sync: string | null;
}

export interface ConnectRequest {
  bank: string;
  country: string;
  psu_type?: PsuType;
  /** The connection a renewal replaces. */
  renews?: string;
}

// --- Lenient reading ----------------------------------------------------------------------

type Raw = Record<string, unknown>;

const isObject = (value: unknown): value is Raw => typeof value === 'object' && value !== null && !Array.isArray(value);
const text = (value: unknown, fallback = ''): string => (typeof value === 'string' ? value : fallback);
const textOrNull = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null);
const flag = (value: unknown, fallback = false): boolean => (typeof value === 'boolean' ? value : fallback);
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const numberOrNull = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null);
const oneOf = <T extends string>(value: unknown, choices: readonly T[], fallback: T): T =>
  typeof value === 'string' && (choices as readonly string[]).includes(value) ? (value as T) : fallback;

/** A two-letter country code, upper-cased, or null. */
export function countryCode(value: unknown): string | null {
  return typeof value === 'string' && /^[A-Za-z]{2}$/.test(value.trim()) ? value.trim().toUpperCase() : null;
}

export function readBank(value: unknown): Bank | null {
  if (!isObject(value) || typeof value.name !== 'string' || !value.name) return null;
  const types = list(value.psu_types).filter((t): t is PsuType => t === 'personal' || t === 'business');
  return {
    name: value.name,
    country: countryCode(value.country) ?? '',
    logo: safeUrl(value.logo),
    psu_types: types.length > 0 ? types : ['personal'],
    max_consent_days: numberOrNull(value.max_consent_days),
    beta: flag(value.beta),
  };
}

function readBalance(value: unknown): Balance | null {
  if (!isObject(value)) return null;
  const amount = numberOrNull(value.amount);
  if (amount === null) return null;
  return {
    amount,
    currency: textOrNull(value.currency),
    kind: textOrNull(value.kind),
    at: textOrNull(value.at),
    read_at: textOrNull(value.read_at),
  };
}

export function readBankAccount(value: unknown): BankAccount | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  const tail = textOrNull(value.iban_tail);
  return {
    id: value.id,
    name: text(value.name, text(value.product, value.id)),
    iban_tail: tail && /^\d{1,4}$/.test(tail) ? tail : null,
    currency: textOrNull(value.currency),
    product: textOrNull(value.product),
    kind: textOrNull(value.kind),
    balance: readBalance(value.balance),
  };
}

export function readConnection(value: unknown): Connection | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  const daysLeft = numberOrNull(value.days_left);
  return {
    id: value.id,
    provider: text(value.provider),
    bank: text(value.bank, value.id),
    country: countryCode(value.country) ?? '',
    psu_type: value.psu_type === 'personal' || value.psu_type === 'business' ? value.psu_type : null,
    status: text(value.status, 'authorized'),
    valid_until: textOrNull(value.valid_until),
    days_left: daysLeft === null ? 0 : Math.max(Math.floor(daysLeft), 0),
    expiring_soon: flag(value.expiring_soon),
    created_at: textOrNull(value.created_at),
    accounts: list(value.accounts)
      .map(readBankAccount)
      .filter((a): a is BankAccount => a !== null),
  };
}

export function readBankFlow(value: unknown): BankFlow | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  return {
    id: value.id,
    bank: text(value.bank),
    country: countryCode(value.country) ?? '',
    // An unknown state reads as still waiting: the next read may know it.
    status: oneOf(value.status, ['waiting', 'done', 'declined', 'failed', 'expired'] as const, 'waiting'),
    expires_at: textOrNull(value.expires_at),
    authorize_url: safeUrl(value.authorize_url),
    connection: readConnection(value.connection),
    error: textOrNull(value.error),
  };
}

export function readBankAlert(value: unknown): BankAlert | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  const fired = value.fired === true ? 1 : numberOrNull(value.fired);
  return {
    id: value.id,
    kind: text(value.kind),
    amount: numberOrNull(value.amount),
    currency: textOrNull(value.currency),
    account_id:textOrNull(value.account_id),
    account: textOrNull(value.account),
    match: textOrNull(value.match),
    created_at: textOrNull(value.created_at),
    muted: flag(value.muted),
    fired: fired === null ? 0 : Math.max(Math.floor(fired), 0),
    last_fired: textOrNull(value.last_fired),
  };
}

export function readBanking(value: unknown): BankingList {
  const raw = isObject(value) ? value : {};
  return {
    provider: text(raw.provider),
    consent_days: numberOrNull(raw.consent_days),
    callback_url: textOrNull(raw.callback_url),
    connections: list(raw.connections)
      .map(readConnection)
      .filter((c): c is Connection => c !== null),
    alerts: list(raw.alerts)
      .map(readBankAlert)
      .filter((a): a is BankAlert => a !== null),
    last_sync: textOrNull(raw.last_sync),
  };
}

function oneFlow(value: unknown): BankFlow {
  const flow = readBankFlow(isObject(value) ? value.flow : null);
  if (!flow) throw new Error('The hub answered no bank sign-in.');
  return flow;
}

function oneConnection(value: unknown): Connection {
  const connection = readConnection(isObject(value) ? value.connection : null);
  if (!connection) throw new Error('The hub answered no bank connection.');
  return connection;
}

// --- Routes -------------------------------------------------------------------------------

/** Where the hub sends the browser back after the bank's consent page (relative to the router). */
export const RETURN_PATH = '/settings/banking';
/** The query key that carries the flow's id on the way back: `/lineup/settings/banking?flow=<id>`. */
export const FLOW_PARAM = 'flow';
/** How often a waiting flow is read, in milliseconds. */
export const FLOW_POLL_MS = 3000;

const connectionPath = (id: string) => `/banking/connections/${encodeURIComponent(id)}`;
const flowPath = (id: string) => `/banking/flows/${encodeURIComponent(id)}`;
const alertPath = (id: string) => `/banking/alerts/${encodeURIComponent(id)}`;

export function bankingQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['banking'] as const,
    queryFn: async () => readBanking(await client.request<unknown>('/banking')),
  });
}

/** The banks of a country whose name holds the words of `q` (all of them with no words). */
export function banksQuery(client: HubClient, country: string, q: string) {
  return queryOptions({
    queryKey: ['banking', 'banks', country, q] as const,
    queryFn: async () => {
      const raw = await client.request<unknown>('/banking/banks', { query: { country, q } });
      return list(isObject(raw) ? raw.banks : null)
        .map(readBank)
        .filter((b): b is Bank => b !== null);
    },
    staleTime: 5 * 60_000,
  });
}

/** Starts a consent (or its renewal); the app then goes to `flow.authorize_url`. */
export async function connectBank(client: HubClient, body: ConnectRequest): Promise<BankFlow> {
  return oneFlow(await client.request<unknown>('/banking/connections', { method: 'POST', body }));
}

export async function getBankFlow(client: HubClient, id: string): Promise<BankFlow> {
  return oneFlow(await client.request<unknown>(flowPath(id), { etag: false }));
}

export function cancelBankFlow(client: HubClient, id: string) {
  return client.request<void>(flowPath(id), { method: 'DELETE' });
}

/** The consent and the balances read again at the aggregator. */
export async function refreshConnection(client: HubClient, id: string): Promise<Connection> {
  return oneConnection(await client.request<unknown>(`${connectionPath(id)}/refresh`, { method: 'POST', body: {} }));
}

/** The session is revoked at the aggregator too. */
export function removeConnection(client: HubClient, id: string) {
  return client.request<void>(connectionPath(id), { method: 'DELETE' });
}

export function removeAlert(client: HubClient, id: string) {
  return client.request<void>(alertPath(id), { method: 'DELETE' });
}

// --- The hubs' Bank accounts ----------------------------------------------------------------

export type Space = 'pro' | 'perso';

/** The hub that lists a connection: Pro for a business consent, Perso for the rest. */
export const spaceOf = (connection: Connection): Space => (connection.psu_type === 'business' ? 'pro' : 'perso');

export interface BankTransaction {
  id: string;
  /** `YYYY-MM-DD`; null for a pending one without a date. */
  date: string | null;
  /** Positive: `direction` says which way it went. */
  amount: number;
  currency: string | null;
  direction: 'in' | 'out';
  status: 'booked' | 'pending';
  /** Other people's words: rendered as text only. */
  label: string;
  counterparty: string | null;
}

export interface BankTransactions {
  account_id: string;
  transactions: BankTransaction[];
  read_at: string | null;
}

export function readBankTransaction(value: unknown): BankTransaction | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  return {
    id: value.id,
    date: textOrNull(value.date),
    amount: Math.abs(numberOrNull(value.amount) ?? 0),
    currency: textOrNull(value.currency),
    direction: oneOf(value.direction, ['in', 'out'] as const, 'out'),
    status: oneOf(value.status, ['booked', 'pending'] as const, 'booked'),
    label: text(value.label),
    counterparty: textOrNull(value.counterparty),
  };
}

export function readBankTransactions(value: unknown): BankTransactions {
  const raw = isObject(value) ? value : {};
  return {
    account_id: text(raw.account_id),
    transactions: list(raw.transactions)
      .map(readBankTransaction)
      .filter((t): t is BankTransaction => t !== null),
    read_at: textOrNull(raw.read_at),
  };
}

/** One account's movements of the last `days`, read at the bank when asked. */
export function bankTransactionsQuery(client: HubClient, accountId: string, days = 30) {
  return queryOptions({
    queryKey: ['banking', 'transactions', accountId, days] as const,
    queryFn: async () =>
      readBankTransactions(
        await client.request<unknown>(`/banking/accounts/${encodeURIComponent(accountId)}/transactions`, { query: { days: String(days) } }),
      ),
    staleTime: 60_000,
  });
}

// --- The browser ---------------------------------------------------------------------------

/** The country chosen last time a bank was connected, kept on this device. */
export const lastCountry = localValue<string | null>('lineup.banking.country.v1', null, countryCode);

/** The browser's region ("fr-FR" gives FR), when its language names one. */
export function browserCountry(): string | null {
  if (typeof navigator === 'undefined') return null;
  const tags = navigator.languages?.length ? navigator.languages : navigator.language ? [navigator.language] : [];
  for (const tag of tags) {
    try {
      const region = new Intl.Locale(tag).region;
      if (region && /^[A-Z]{2}$/.test(region)) return region;
    } catch {
      // An odd tag: the next one may say.
    }
  }
  return null;
}

/** The country the connect sheet opens on: the last chosen, else the browser's region, else FR. */
export function suggestedCountry(): string {
  return lastCountry.get() ?? browserCountry() ?? 'FR';
}

/** Leaving for the bank's consent page, in this tab; a seam the tests replace. */
export const browser = {
  go(url: string): void {
    window.location.assign(url);
  },
};
