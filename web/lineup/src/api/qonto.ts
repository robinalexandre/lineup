/**
 * The Pro hub's Qonto part (`GET /qonto`, feature `qonto`): each organisation's accounts, its
 * unpaid invoices and its drafts, read-only. Clients and numbers are other people's words,
 * rendered as text only. Read leniently: one odd organisation never hides the others.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export interface QontoAccount {
  id: string;
  name: string;
  iban_tail: string | null;
  balance: number | null;
  currency: string | null;
}

export interface QontoInvoice {
  id: string;
  number: string | null;
  client: string | null;
  amount: number | null;
  currency: string | null;
  status: string;
  issued_on: string | null;
  due_on: string | null;
  overdue: boolean;
}

export interface QontoOrganisation {
  name: string;
  label: string;
  error: string | null;
  accounts: QontoAccount[];
  unpaid_invoices: QontoInvoice[];
  draft_invoices: QontoInvoice[];
}

export interface QontoPage {
  organisations: QontoOrganisation[];
  read_at: string | null;
}

type Raw = Record<string, unknown>;

const isObject = (value: unknown): value is Raw => typeof value === 'object' && value !== null && !Array.isArray(value);
const text = (value: unknown, fallback = ''): string => (typeof value === 'string' ? value : fallback);
const textOrNull = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null);
const numberOrNull = (value: unknown): number | null => (typeof value === 'number' && Number.isFinite(value) ? value : null);
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const all = <T>(value: unknown, read: (item: unknown) => T | null): T[] => list(value).map(read).filter((item): item is T => item !== null);

function readAccount(value: unknown): QontoAccount | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  const tail = textOrNull(value.iban_tail);
  return {
    id: value.id,
    name: text(value.name, value.id),
    iban_tail: tail && /^\d{1,4}$/.test(tail) ? tail : null,
    balance: numberOrNull(value.balance),
    currency: textOrNull(value.currency),
  };
}

export function readInvoice(value: unknown): QontoInvoice | null {
  if (!isObject(value) || typeof value.id !== 'string' || !value.id) return null;
  return {
    id: value.id,
    number: textOrNull(value.number),
    client: textOrNull(value.client),
    amount: numberOrNull(value.amount),
    currency: textOrNull(value.currency),
    status: text(value.status),
    issued_on: textOrNull(value.issued_on),
    due_on: textOrNull(value.due_on),
    overdue: value.overdue === true,
  };
}

function readOrganisation(value: unknown): QontoOrganisation | null {
  if (!isObject(value) || typeof value.name !== 'string' || !value.name) return null;
  return {
    name: value.name,
    label: text(value.label),
    error: textOrNull(value.error),
    accounts: all(value.accounts, readAccount),
    unpaid_invoices: all(value.unpaid_invoices, readInvoice),
    draft_invoices: all(value.draft_invoices, readInvoice),
  };
}

export function readQonto(value: unknown): QontoPage {
  const raw = isObject(value) ? value : {};
  return { organisations: all(raw.organisations, readOrganisation), read_at: textOrNull(raw.read_at) };
}

/** The name shown: the label set on the hub, else the connector's name. */
export const organisationTitle = (org: QontoOrganisation): string => org.label || org.name;

export function qontoQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['qonto'] as const,
    queryFn: async () => readQonto(await client.request<unknown>('/qonto')),
    staleTime: 60_000,
  });
}
