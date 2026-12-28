/**
 * Réglages › Comptes bancaires (docs/hub-api.md §41): every bank connected with the user's
 * consent, its accounts with their last known balance, when the consent ends, and the standing
 * alerts set through the assistant. Bank and account names come from the hub as text: React
 * renders them, never as markup.
 *
 * Coming back from the bank's consent page, the hub sends the browser here with `?flow=<id>`:
 * the flow is then read until it ends, and the query leaves the address at once.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { useSearchParams } from 'react-router';
import {
  FLOW_PARAM,
  bankingQuery,
  refreshConnection,
  removeAlert,
  removeConnection,
  type BankAccount,
  type BankAlert,
  type BankingList,
  type Connection,
} from '../../api/banking';
import { hub } from '../../api/hub';
import { ConfirmDialog } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { agoAge, parseInstant } from '../../shared/format';
import { useNow } from '../../shared/hooks';
import { locale } from '../../shared/i18n';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem, FormSection } from '../settings/AssistantParts';
import { BankFlowDialog, ConnectBankDialog } from './ConnectBankDialog';
import { bankingCopy as copy } from './copy';
import { bankingErrorText } from './errors';
import './banking.css';

type Sheet = { kind: 'connect' } | { kind: 'renew'; connection: Connection } | null;

export function BankingScreen() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const now = useNow();
  const list = useQuery({ ...bankingQuery(hub), retry: false });
  const [sheet, setSheet] = useState<Sheet>(null);
  const [removing, setRemoving] = useState<Connection | null>(null);
  const [removingAlert, setRemovingAlert] = useState<BankAlert | null>(null);
  const [busy, setBusy] = useState<Record<string, 'refresh' | 'remove' | undefined>>({});
  /** A failed action, under the row it names, until the next try. */
  const [problems, setProblems] = useState<Record<string, string | undefined>>({});
  const [params, setParams] = useSearchParams();
  const returning = params.get(FLOW_PARAM);

  const update = (change: (data: BankingList) => BankingList) =>
    queryClient.setQueryData(bankingQuery(hub).queryKey, (old) => (old ? change(old) : old));

  const setBusyFor = (id: string, work: 'refresh' | 'remove' | undefined) => setBusy((all) => ({ ...all, [id]: work }));
  const setProblemFor = (id: string, text: string | undefined) => setProblems((all) => ({ ...all, [id]: text }));

  const leaveFlow = () => {
    const next = new URLSearchParams(params);
    next.delete(FLOW_PARAM);
    setParams(next, { replace: true });
  };

  const connected = (connection: Connection) => {
    update((data) => ({ ...data, connections: [...data.connections.filter((c) => c.id !== connection.id), connection] }));
    toast.show({ text: copy.connected(connection.bank) });
    void list.refetch();
  };

  const refresh = async (connection: Connection) => {
    setBusyFor(connection.id, 'refresh');
    setProblemFor(connection.id, undefined);
    try {
      const after = await refreshConnection(hub, connection.id);
      update((data) => ({ ...data, connections: data.connections.map((c) => (c.id === after.id ? after : c)) }));
      toast.show({ text: copy.refreshed(after.bank) });
    } catch (error) {
      setProblemFor(connection.id, bankingErrorText(error));
    } finally {
      setBusyFor(connection.id, undefined);
    }
  };

  const remove = async (connection: Connection) => {
    setBusyFor(connection.id, 'remove');
    setProblemFor(connection.id, undefined);
    try {
      await removeConnection(hub, connection.id);
      // The hub drops the alerts bound to its accounts with it.
      const gone = new Set(connection.accounts.map((a) => a.id));
      update((data) => ({
        ...data,
        connections: data.connections.filter((c) => c.id !== connection.id),
        alerts: data.alerts.filter((a) => a.account_id === null || !gone.has(a.account_id)),
      }));
      toast.show({ text: copy.removed(connection.bank) });
    } catch (error) {
      setProblemFor(connection.id, bankingErrorText(error));
    } finally {
      setBusyFor(connection.id, undefined);
    }
  };

  const dropAlert = async (alert: BankAlert) => {
    setBusyFor(alert.id, 'remove');
    setProblemFor(alert.id, undefined);
    try {
      await removeAlert(hub, alert.id);
      update((data) => ({ ...data, alerts: data.alerts.filter((a) => a.id !== alert.id) }));
    } catch (error) {
      setProblemFor(alert.id, bankingErrorText(error));
    } finally {
      setBusyFor(alert.id, undefined);
    }
  };

  const data = list.data;
  const connections = data?.connections ?? [];
  const lastSync = parseInstant(data?.last_sync);

  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.intro}</p>
      {list.error ? <AssistantProblem text={bankingErrorText(list.error)} onRetry={() => void list.refetch()} /> : null}
      {!list.error && list.isPending ? (
        <div className="banking__skeleton" aria-busy="true" aria-label={copy.loading}>
          <span className="skeleton" />
          <span className="skeleton skeleton--short" />
          <span className="skeleton" />
        </div>
      ) : null}
      {data ? (
        <p className="t-footnote t-secondary" data-testid="banking-last-sync">
          {lastSync ? copy.lastSync(agoAge(lastSync, now)) : copy.neverSynced}
        </p>
      ) : null}
      {data && connections.length === 0 ? (
        <div className="banking__empty">
          <p className="t-headline">{copy.empty}</p>
          <p className="t-secondary">{copy.emptyHint}</p>
        </div>
      ) : null}
      {connections.map((connection) => (
        <ConnectionCard
          key={connection.id}
          connection={connection}
          now={now}
          busy={busy[connection.id]}
          problem={problems[connection.id]}
          onRenew={() => setSheet({ kind: 'renew', connection })}
          onRefresh={() => void refresh(connection)}
          onRemove={() => setRemoving(connection)}
        />
      ))}
      {data ? (
        <button type="button" className="button button--primary banking__connect" onClick={() => setSheet({ kind: 'connect' })}>
          {copy.connect}
        </button>
      ) : null}
      {data ? (
        <FormSection title={copy.alerts.title} footer={copy.alerts.footer}>
          {data.alerts.length === 0 ? <p className="assistant-row t-secondary">{copy.alerts.empty}</p> : null}
          {data.alerts.map((alert) => (
            <AlertRow
              key={alert.id}
              alert={alert}
              connections={connections}
              now={now}
              busy={busy[alert.id] !== undefined}
              problem={problems[alert.id]}
              onRemove={() => setRemovingAlert(alert)}
            />
          ))}
        </FormSection>
      ) : null}
      {sheet ? (
        <ConnectBankDialog
          renewing={sheet.kind === 'renew' ? sheet.connection : null}
          consentDays={data?.consent_days ?? null}
          onClose={() => setSheet(null)}
        />
      ) : null}
      {returning ? <BankFlowDialog flowId={returning} onClose={leaveFlow} onDone={connected} /> : null}
      {removing ? (
        <ConfirmDialog
          title={copy.disconnectTitle(removing.bank)}
          message={copy.disconnectMessage}
          confirm={copy.disconnect}
          cancel={commonCopy.cancel}
          onCancel={() => setRemoving(null)}
          onConfirm={() => {
            const connection = removing;
            setRemoving(null);
            void remove(connection);
          }}
        />
      ) : null}
      {removingAlert ? (
        <ConfirmDialog
          title={copy.alerts.removeTitle}
          message={copy.alerts.removeMessage(alertSentence(removingAlert, connections))}
          confirm={copy.alerts.remove}
          cancel={commonCopy.cancel}
          onCancel={() => setRemovingAlert(null)}
          onConfirm={() => {
            const alert = removingAlert;
            setRemovingAlert(null);
            void dropAlert(alert);
          }}
        />
      ) : null}
    </AssistantPage>
  );
}

/** "1 842,50 €", or the bare number when no currency is known. */
export function money(amount: number, currency: string | null): string {
  if (currency && /^[A-Za-z]{3}$/.test(currency)) {
    try {
      // A whole amount ("500 €") keeps no cents; a balance keeps its two.
      const digits = Number.isInteger(amount) ? 0 : 2;
      return new Intl.NumberFormat(locale(), {
        style: 'currency',
        currency: currency.toUpperCase(),
        minimumFractionDigits: digits,
        maximumFractionDigits: 2,
      }).format(amount);
    } catch {
      // An unknown currency code: the number alone.
    }
  }
  return new Intl.NumberFormat(locale(), { maximumFractionDigits: 2 }).format(amount);
}

const KNOWN_STATUS = ['authorized', 'expired', 'revoked'] as const;
type KnownStatus = (typeof KNOWN_STATUS)[number];
const statusOf = (connection: Connection): KnownStatus | 'unknown' =>
  (KNOWN_STATUS as readonly string[]).includes(connection.status) ? (connection.status as KnownStatus) : 'unknown';

function ConnectionCard({
  connection,
  now,
  busy,
  problem,
  onRenew,
  onRefresh,
  onRemove,
}: {
  connection: Connection;
  now: Date;
  busy: 'refresh' | 'remove' | undefined;
  problem: string | undefined;
  onRenew: () => void;
  onRefresh: () => void;
  onRemove: () => void;
}) {
  const status = statusOf(connection);
  const until = parseInstant(connection.valid_until);
  const untilText = until ? new Intl.DateTimeFormat(locale(), { day: 'numeric', month: 'long', year: 'numeric' }).format(until) : null;
  const needsRenewal = status !== 'authorized' || connection.expiring_soon;
  return (
    <section className="banking__connection" aria-label={connection.bank} data-testid={`bank-${connection.id}`}>
      <div className="banking__head">
        <div className="assistant-row__text">
          <p className="t-headline" data-hub-content>
            {connection.bank}
          </p>
          <p className="t-subheadline t-secondary">
            {untilText && status === 'authorized' ? copy.validUntil(untilText) : untilText ?? connection.country}
            {status === 'authorized' && connection.expiring_soon ? ` · ${connection.days_left > 0 ? copy.expiresIn(connection.days_left) : copy.expiresToday}` : null}
          </p>
        </div>
        <span className={`chip banking__status banking__status--${status}${connection.expiring_soon && status === 'authorized' ? ' chip--amber' : ''}`}>
          {copy.status[status]}
        </span>
      </div>
      {needsRenewal ? <p className="t-footnote banking__renew-hint">{copy.renewHint}</p> : null}
      <FormSection title={copy.accounts}>
        {connection.accounts.length === 0 ? <p className="assistant-row t-secondary">{copy.noAccounts}</p> : null}
        {connection.accounts.map((account) => (
          <AccountRow key={account.id} account={account} now={now} />
        ))}
      </FormSection>
      {problem ? <AssistantProblem text={problem} onRetry={busy ? undefined : onRefresh} /> : null}
      <div className="assistant-row__actions banking__actions" role="group" aria-label={copy.actions(connection.bank)}>
        <PendingButton className="button--plain" onClick={onRefresh} pending={busy === 'refresh'} expecting="seconds" disabled={busy === 'remove'}>
          {busy === 'refresh' ? copy.refreshing : copy.refresh}
        </PendingButton>
        <button type="button" className={`button ${needsRenewal ? 'button--primary' : 'button--plain'}`} onClick={onRenew} disabled={busy !== undefined}>
          {copy.renew}
        </button>
        <PendingButton className="button--plain assistant-row__destructive" onClick={onRemove} pending={busy === 'remove'} expecting="seconds" disabled={busy === 'refresh'}>
          {busy === 'remove' ? copy.disconnecting : copy.disconnect}
        </PendingButton>
      </div>
    </section>
  );
}

function AccountRow({ account, now }: { account: BankAccount; now: Date }) {
  const at = parseInstant(account.balance?.at);
  const details = [account.product && account.product !== account.name ? account.product : null, account.iban_tail ? copy.ibanTail(account.iban_tail) : null].filter(
    (d): d is string => d !== null,
  );
  return (
    <div className="assistant-row banking__account" data-testid={`bank-account-${account.id}`}>
      <div className="assistant-row__text">
        <p className="t-headline" data-hub-content>
          {account.name}
        </p>
        {details.length ? (
          <p className="t-subheadline t-secondary" data-hub-content>
            {details.join(' · ')}
          </p>
        ) : null}
      </div>
      <div className="banking__balance">
        <p className="t-headline banking__amount">{account.balance ? money(account.balance.amount, account.balance.currency ?? account.currency) : copy.noBalance}</p>
        {at ? <p className="t-footnote t-secondary">{copy.balanceAt(agoAge(at, now))}</p> : null}
      </div>
    </div>
  );
}

/** "Solde à 500 € ou moins sur Compte courant", "Virement entrant de ACME d’au moins 1 000 €". */
export function alertSentence(alert: BankAlert, connections: Connection[]): string {
  const account = connections.flatMap((c) => c.accounts).find((a) => a.id === alert.account_id);
  const currency = alert.currency ?? account?.currency ?? null;
  const amount = alert.amount === null ? null : money(alert.amount, currency);
  const where = alert.account ?? account?.name;
  const parts: string[] = [];
  switch (alert.kind) {
    case 'balance_below':
      parts.push(copy.alerts.balanceBelow(amount ?? '…'));
      break;
    case 'balance_above':
      parts.push(copy.alerts.balanceAbove(amount ?? '…'));
      break;
    case 'incoming_transfer':
      parts.push(alert.match ? copy.alerts.incomingFrom(alert.match) : copy.alerts.incomingTransfer);
      if (amount) parts.push(copy.alerts.atLeast(amount));
      break;
    case 'expense_above':
      parts.push(copy.alerts.expenseAbove(amount ?? '…'));
      if (alert.match) parts.push(copy.alerts.matching(alert.match));
      break;
    default:
      parts.push(alert.kind);
  }
  parts.push(where ? copy.alerts.onAccount(where) : copy.alerts.allAccounts);
  return parts.join(' ');
}

function AlertRow({
  alert,
  connections,
  now,
  busy,
  problem,
  onRemove,
}: {
  alert: BankAlert;
  connections: Connection[];
  now: Date;
  busy: boolean;
  problem: string | undefined;
  onRemove: () => void;
}) {
  const sentence = alertSentence(alert, connections);
  const fired = parseInstant(alert.last_fired);
  const notes = [alert.muted ? copy.alerts.muted : null, fired ? copy.alerts.lastFired(agoAge(fired, now)) : null].filter((n): n is string => n !== null);
  return (
    <div className="assistant-row banking__alert" data-testid={`bank-alert-${alert.id}`}>
      <div className="assistant-row__text">
        <p className="t-headline">{sentence}</p>
        {notes.length ? <p className="t-footnote t-secondary">{notes.join(' · ')}</p> : null}
        {problem ? <AssistantProblem text={problem} /> : null}
      </div>
      <div className="assistant-row__actions" role="group" aria-label={copy.alerts.actions(sentence)}>
        <PendingButton className="button--plain assistant-row__destructive" onClick={onRemove} pending={busy}>
          {copy.alerts.remove}
        </PendingButton>
      </div>
    </div>
  );
}
