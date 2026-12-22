/**
 * The Pro hub's Qonto part (`GET /qonto`, feature `qonto`): each organisation's accounts, its
 * unpaid invoices and its drafts, read-only. Clients and numbers are other people's words,
 * rendered as text only. Read leniently: one odd organisation never hides the others.
 */

import { queryOptions } from '@tanstack/react-query';
import { readBankTransactions } from './banking';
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

export interface QontoInvoiceItem {
  title: string;
  description: string | null;
  quantity: number | null;
  unit_price: number | null;
  /** `0.2` for 20 %. */
  vat_rate: number | null;
  /** Without VAT. */
  subtotal: number | null;
}

/** One invoice in full; `pdf` says whether Qonto has one, a draft's may be missing. */
export interface QontoInvoiceDetail extends QontoInvoice {
  pdf: boolean;
  vat_amount: number | null;
  header: string | null;
  footer: string | null;
  terms: string | null;
  items: QontoInvoiceItem[];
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

function readItem(value: unknown): QontoInvoiceItem | null {
  if (!isObject(value)) return null;
  return {
    title: text(value.title),
    description: textOrNull(value.description),
    quantity: numberOrNull(value.quantity),
    unit_price: numberOrNull(value.unit_price),
    vat_rate: numberOrNull(value.vat_rate),
    subtotal: numberOrNull(value.subtotal),
  };
}

export function readInvoiceDetail(value: unknown): QontoInvoiceDetail | null {
  const raw = isObject(value) ? value.invoice : null;
  const invoice = readInvoice(raw);
  if (!invoice || !isObject(raw)) return null;
  return {
    ...invoice,
    pdf: raw.pdf === true,
    vat_amount: numberOrNull(raw.vat_amount),
    header: textOrNull(raw.header),
    footer: textOrNull(raw.footer),
    terms: textOrNull(raw.terms),
    items: all(raw.items, readItem),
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

const invoicePath = (org: string, id: string) => `/qonto/${encodeURIComponent(org)}/invoices/${encodeURIComponent(id)}`;

export function qontoInvoiceQuery(client: HubClient, org: string, id: string) {
  return queryOptions({
    queryKey: ['qonto', 'invoice', org, id] as const,
    queryFn: async () => readInvoiceDetail(await client.request<unknown>(invoicePath(org, id))),
    staleTime: 60_000,
  });
}

export function qontoInvoicePdfQuery(client: HubClient, org: string, id: string) {
  return queryOptions({
    queryKey: ['qonto', 'invoice', org, id, 'pdf'] as const,
    queryFn: async ({ signal }) => client.blob(`${invoicePath(org, id)}/pdf`, { signal, timeoutMs: 60_000 }),
    staleTime: 60_000,
    gcTime: 0,
  });
}

/** One Qonto account's movements of the last `days`, in the shape of the other banks'. */
export function qontoTransactionsQuery(client: HubClient, org: string, accountId: string, days = 30) {
  return queryOptions({
    queryKey: ['qonto', 'transactions', org, accountId, days] as const,
    queryFn: async () =>
      readBankTransactions(
        await client.request<unknown>(`/qonto/${encodeURIComponent(org)}/accounts/${encodeURIComponent(accountId)}/transactions`, {
          query: { days: String(days) },
        }),
      ),
    staleTime: 60_000,
  });
}
