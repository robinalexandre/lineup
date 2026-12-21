/**
 * The hubs' Bank accounts (docs/hub-api.md §41): one screen for both spaces. Perso lists the
 * personal banks, Pro the business ones and then Qonto when the hub has it. The totals per
 * currency come first, then each account; an account opens its last 30 days read at the bank.
 * Adding, renewing and removing a bank stay in Réglages › Comptes bancaires (the gear).
 * Bank names, labels and clients come from the hub as text: React renders them, never markup.
 */

import { useQuery } from '@tanstack/react-query';
import { useId, useState, type ReactNode } from 'react';
import { Link, useParams } from 'react-router';
import { bankingQuery, bankTransactionsQuery, spaceOf, type BankAccount, type BankTransaction, type Connection, type Space } from '../../api/banking';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { organisationTitle, qontoQuery, type QontoInvoice, type QontoOrganisation } from '../../api/qonto';
import { paths } from '../../app/links';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { agoAge, parseInstant } from '../../shared/format';
import { useNow } from '../../shared/hooks';
import { locale } from '../../shared/i18n';
import { offers } from '../../shared/assistant';
import { AssistantProblem, FormSection } from '../settings/AssistantParts';
import { money } from './BankingScreen';
import { bankingCopy } from './copy';
import { bankingErrorText } from './errors';
import { bankHubCopy as copy } from './hubCopy';
import './banking.css';
import './bankHub.css';

const spaceParam = (value: string | undefined): Space => (value === 'pro' ? 'pro' : 'perso');

/** `YYYY-MM-DD` as a short day ("19 nov."), or null. */
function day(iso: string | null): string | null {
  const match = iso ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso) : null;
  if (!match) return null;
  const date = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]), 12);
  return new Intl.DateTimeFormat(locale(), { day: 'numeric', month: 'short' }).format(date);
}

/** The balances added up per currency, largest first. */
export function totals(balances: { amount: number; currency: string | null }[]): { currency: string; amount: number }[] {
  const sums = new Map<string, number>();
  for (const { amount, currency } of balances) {
    const key = (currency ?? 'EUR').toUpperCase();
    sums.set(key, (sums.get(key) ?? 0) + amount);
  }
  return [...sums.entries()].map(([currency, amount]) => ({ currency, amount })).sort((a, b) => Math.abs(b.amount) - Math.abs(a.amount));
}

function BankPage({ title, children, back }: { title: string; children: ReactNode; back?: { to: string; label: string } }) {
  const titleId = useId();
  return (
    <section className="settings assistant bank-hub" aria-labelledby={titleId}>
      {back ? (
        <Link className="button button--plain settings__back" to={back.to}>
          <Icon name="back" size={14} />
          {back.label}
        </Link>
      ) : null}
      <div className="bank-hub__head">
        <h1 className="t-large-title" id={titleId} data-hub-content>
          {title}
        </h1>
        <Link className="button button--plain bank-hub__settings" to={paths.banking()} aria-label={copy.settings} title={copy.settings}>
          <Icon name="settings" size={18} />
        </Link>
      </div>
      {children}
    </section>
  );
}

export function BankAccountsScreen() {
  const space = spaceParam(useParams().space);
  const now = useNow();
  const showsBanks = offers('banking');
  const showsQonto = space === 'pro' && offers('qonto');
  const banks = useQuery({ ...bankingQuery(hub), retry: false, enabled: showsBanks });
  const qonto = useQuery({ ...qontoQuery(hub), retry: false, enabled: showsQonto });
  const [invoice, setInvoice] = useState<QontoInvoice | null>(null);

  const connections = (banks.data?.connections ?? []).filter((c) => spaceOf(c) === space);
  const accounts = connections.flatMap((connection) => connection.accounts.map((account) => ({ connection, account })));
  const organisations = showsQonto ? qonto.data?.organisations ?? [] : [];
  const loading = (showsBanks && banks.isPending) || (showsQonto && qonto.isPending);
  const sums = totals(accounts.flatMap(({ account }) => (account.balance ? [{ amount: account.balance.amount, currency: account.balance.currency ?? account.currency }] : [])));

  return (
    <BankPage title={copy.title}>
      {showsBanks && banks.error ? <AssistantProblem text={bankingErrorText(banks.error)} onRetry={() => void banks.refetch()} /> : null}
      {loading ? (
        <div className="banking__skeleton" aria-busy="true" aria-label={bankingCopy.loading}>
          <span className="skeleton" />
          <span className="skeleton skeleton--short" />
        </div>
      ) : null}
      {showsBanks && banks.data && accounts.length === 0 && organisations.length === 0 && !loading ? (
        <div className="banking__empty" data-testid="bank-hub-empty">
          <p className="t-headline">{space === 'pro' ? copy.emptyPro : copy.emptyPerso}</p>
          <p className="t-secondary">{copy.emptyText}</p>
          <Link className="button button--primary banking__connect" to={paths.banking()}>
            {copy.connect}
          </Link>
        </div>
      ) : null}
      {accounts.length > 0 ? (
        <>
          <div className="bank-hub__totals" data-testid="bank-hub-totals">
            <p className="t-footnote t-secondary">{copy.total}</p>
            {sums.map((total) => (
              <p key={total.currency} className="t-title2 bank-hub__total">
                {money(total.amount, total.currency)}
              </p>
            ))}
          </div>
          <FormSection title={copy.accounts}>
            {accounts.map(({ connection, account }) => (
              <AccountLine key={account.id} space={space} connection={connection} account={account} now={now} />
            ))}
          </FormSection>
        </>
      ) : null}
      {showsQonto && qonto.error ? <AssistantProblem text={bankingErrorText(qonto.error)} onRetry={() => void qonto.refetch()} /> : null}
      {organisations.map((org) => (
        <QontoOrganisationPart key={org.name} org={org} onOpen={setInvoice} />
      ))}
      {invoice ? <InvoiceDialog invoice={invoice} onClose={() => setInvoice(null)} /> : null}
    </BankPage>
  );
}

function AccountLine({ space, connection, account, now }: { space: Space; connection: Connection; account: BankAccount; now: Date }) {
  const read = parseInstant(account.balance?.read_at ?? account.balance?.at);
  const details = [connection.bank, account.iban_tail ? bankingCopy.ibanTail(account.iban_tail) : null].filter((d): d is string => d !== null);
  return (
    <Link className="assistant-row banking__account bank-hub__account" to={paths.bankAccount(space, account.id)} data-testid={`bank-hub-account-${account.id}`}>
      <div className="assistant-row__text">
        <p className="t-headline" data-hub-content>
          {account.name}
        </p>
        <p className="t-subheadline t-secondary" data-hub-content>
          {details.join(' · ')}
        </p>
      </div>
      <div className="banking__balance">
        <p className="t-headline banking__amount">{account.balance ? money(account.balance.amount, account.balance.currency ?? account.currency) : bankingCopy.noBalance}</p>
        {read ? <p className="t-footnote t-secondary">{copy.readAgo(agoAge(read, now))}</p> : null}
      </div>
    </Link>
  );
}

export function BankAccountScreen() {
  const params = useParams();
  const space = spaceParam(params.space);
  const id = params.id ?? '';
  const now = useNow();
  const banks = useQuery({ ...bankingQuery(hub), retry: false });
  const movements = useQuery({ ...bankTransactionsQuery(hub, id), retry: false });
  const found = (banks.data?.connections ?? []).flatMap((connection) => connection.accounts.map((account) => ({ connection, account }))).find((pair) => pair.account.id === id);
  const read = parseInstant(movements.data?.read_at);
  const ended = isHubError(movements.error) && movements.error.status === 409;

  return (
    <BankPage title={found?.account.name ?? copy.title} back={{ to: paths.bankAccounts(space), label: copy.back }}>
      {found ? (
        <FormSection>
          <AccountLine space={space} connection={found.connection} account={found.account} now={now} />
        </FormSection>
      ) : null}
      {ended ? <AssistantProblem text={copy.consentEnded} /> : null}
      {movements.error && !ended ? (
        <AssistantProblem
          text={isHubError(movements.error) && movements.error.status === 404 ? copy.unknownAccount : bankingErrorText(movements.error)}
          onRetry={() => void movements.refetch()}
        />
      ) : null}
      {movements.isPending ? (
        <div className="banking__skeleton" aria-busy="true" aria-label={bankingCopy.loading}>
          <span className="skeleton" />
          <span className="skeleton" />
        </div>
      ) : null}
      {movements.data ? (
        <FormSection title={copy.recent} footer={read ? copy.readAtBank(agoAge(read, now)) : undefined}>
          {movements.data.transactions.length === 0 ? <p className="assistant-row t-secondary">{copy.noMovement}</p> : null}
          {movements.data.transactions.map((transaction) => (
            <TransactionRow key={transaction.id} transaction={transaction} />
          ))}
        </FormSection>
      ) : null}
    </BankPage>
  );
}

function TransactionRow({ transaction }: { transaction: BankTransaction }) {
  const title = transaction.counterparty ?? transaction.label;
  const context = [day(transaction.date), transaction.counterparty && transaction.counterparty !== transaction.label ? transaction.label : null].filter(
    (part): part is string => part !== null && part !== '',
  );
  const signed = transaction.direction === 'in' ? transaction.amount : -transaction.amount;
  const amount = money(signed, transaction.currency);
  return (
    <div className="assistant-row bank-hub__movement" data-testid={`bank-movement-${transaction.id}`}>
      <div className="assistant-row__text">
        <p className="t-headline" data-hub-content>
          {title}
        </p>
        {context.length ? (
          <p className="t-subheadline t-secondary" data-hub-content>
            {context.join(' · ')}
          </p>
        ) : null}
      </div>
      <div className="banking__balance">
        <p className={`t-headline banking__amount bank-hub__amount--${transaction.direction}`}>{transaction.direction === 'in' ? `+${amount}` : amount}</p>
        {transaction.status === 'pending' ? <p className="t-footnote bank-hub__pending">{copy.pending}</p> : null}
      </div>
    </div>
  );
}

function QontoOrganisationPart({ org, onOpen }: { org: QontoOrganisation; onOpen: (invoice: QontoInvoice) => void }) {
  return (
    <div className="bank-hub__qonto" data-testid={`qonto-${org.name}`}>
      <FormSection title={`${organisationTitle(org)} · Qonto`}>
        {org.error ? <AssistantProblem text={org.error} /> : null}
        {org.accounts.map((account) => (
          <div key={account.id} className="assistant-row banking__account">
            <div className="assistant-row__text">
              <p className="t-headline" data-hub-content>
                {account.name}
              </p>
              {account.iban_tail ? <p className="t-subheadline t-secondary">{bankingCopy.ibanTail(account.iban_tail)}</p> : null}
            </div>
            <p className="t-headline banking__amount">{account.balance === null ? bankingCopy.noBalance : money(account.balance, account.currency)}</p>
          </div>
        ))}
      </FormSection>
      <Invoices title={copy.qonto.unpaid} empty={copy.qonto.unpaidNone} invoices={org.unpaid_invoices} onOpen={onOpen} />
      <Invoices title={copy.qonto.drafts} empty={copy.qonto.draftsNone} invoices={org.draft_invoices} onOpen={onOpen} />
    </div>
  );
}

function Invoices({ title, empty, invoices, onOpen }: { title: string; empty: string; invoices: QontoInvoice[]; onOpen: (invoice: QontoInvoice) => void }) {
  return (
    <FormSection title={title}>
      {invoices.length === 0 ? <p className="assistant-row t-secondary">{empty}</p> : null}
      {invoices.map((invoice) => {
        const due = day(invoice.due_on);
        const context = [invoice.number ?? copy.qonto.noNumber, due ? copy.qonto.due(due) : null, invoice.overdue ? copy.qonto.overdue : null].filter(
          (part): part is string => part !== null,
        );
        return (
          <button
            key={invoice.id}
            type="button"
            className={`assistant-row bank-hub__invoice${invoice.overdue ? ' bank-hub__invoice--overdue' : ''}`}
            onClick={() => onOpen(invoice)}
            data-testid={`qonto-invoice-${invoice.id}`}
          >
            <span className="assistant-row__text">
              <span className="t-headline" data-hub-content>
                {invoice.client ?? '—'}
              </span>
              <span className="t-subheadline bank-hub__invoice-context">{context.join(' · ')}</span>
            </span>
            <span className="t-headline banking__amount">{invoice.amount === null ? '—' : money(invoice.amount, invoice.currency)}</span>
          </button>
        );
      })}
    </FormSection>
  );
}

function InvoiceDialog({ invoice, onClose }: { invoice: QontoInvoice; onClose: () => void }) {
  const rows: [string, string | null][] = [
    [copy.qonto.client, invoice.client],
    [copy.qonto.number, invoice.number ?? copy.qonto.noNumber],
    [copy.qonto.amount, invoice.amount === null ? null : money(invoice.amount, invoice.currency)],
    [copy.qonto.status, invoice.status || null],
    [copy.qonto.issued, day(invoice.issued_on)],
    [copy.qonto.dueOn, day(invoice.due_on)],
  ];
  return (
    <Dialog
      title={invoice.number ?? copy.qonto.invoice}
      onClose={onClose}
      footer={
        <button type="button" className="button button--primary" onClick={onClose} data-autofocus>
          {copy.qonto.close}
        </button>
      }
    >
      <dl className="bank-hub__invoice-details">
        {rows
          .filter((row): row is [string, string] => row[1] !== null)
          .map(([term, value]) => (
            <div key={term}>
              <dt className="t-secondary">{term}</dt>
              <dd data-hub-content>{value}</dd>
            </div>
          ))}
      </dl>
    </Dialog>
  );
}
