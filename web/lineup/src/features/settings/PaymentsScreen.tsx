/**
 * Payments (feature `payments`): the one card the assistant may pay with, saved and deleted
 * here. The number lives in this form's state until it is sent, then is dropped; the hub
 * never sends it back. The security code is never asked here.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { deleteCard, expiryOf, paymentsQuery, saveCard } from '../../api/payments';
import { PendingButton } from '../../design/PendingButton';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from './AssistantParts';
import { assistantCopy } from './copy';
import { paymentsCopy as copy } from './paymentsCopy';

const EMPTY = { label: '', number: '', expiry: '', holder: '' };

function wrongField(error: unknown): string {
  const field = isHubError(error, 'invalid') ? (error.body as { field?: unknown } | undefined)?.field : null;
  if (field === 'number') return copy.wrong.number;
  if (field === 'exp_month' || field === 'exp_year') return copy.wrong.expiry;
  return isHubError(error, 'invalid') ? copy.wrong.other : assistantErrorText(error, copy.off);
}

export function PaymentsScreen() {
  const client = useQueryClient();
  const payments = useQuery({ ...paymentsQuery(hub), retry: false });
  const [form, setForm] = useState(EMPTY);
  const [busy, setBusy] = useState<'save' | 'delete' | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [said, setSaid] = useState<string | null>(null);
  const ids = { label: useId(), number: useId(), expiry: useId(), holder: useId(), problem: useId() };
  const card = payments.data?.card ?? null;

  const set = (field: keyof typeof EMPTY) => (event: { target: { value: string } }) =>
    setForm((current) => ({ ...current, [field]: event.target.value }));

  async function save(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const expiry = expiryOf(form.expiry);
    setSaid(null);
    if (!expiry) {
      setProblem(copy.wrong.expiry);
      return;
    }
    setProblem(null);
    setBusy('save');
    try {
      const answer = await saveCard(hub, { number: form.number, ...expiry, holder: form.holder.trim(), label: form.label.trim() });
      client.setQueryData(paymentsQuery(hub).queryKey, answer);
      setForm(EMPTY);
      setSaid(copy.savedNow);
    } catch (error) {
      setProblem(wrongField(error));
    } finally {
      setBusy(null);
    }
  }

  async function remove() {
    if (busy) return;
    setProblem(null);
    setSaid(null);
    setBusy('delete');
    try {
      await deleteCard(hub);
      client.setQueryData(paymentsQuery(hub).queryKey, (state) => (state ? { ...state, card: null } : state));
      setSaid(copy.removed);
    } catch (error) {
      setProblem(assistantErrorText(error, copy.off));
    } finally {
      setBusy(null);
    }
  }

  return (
    <AssistantPage title={copy.title}>
      <p className="mail-send__intro">{copy.intro}</p>
      <p className="assistant__problem" role="note">
        {copy.limit}
      </p>
      {payments.error ? <AssistantProblem text={assistantErrorText(payments.error, copy.off)} onRetry={() => void payments.refetch()} /> : null}
      {payments.isPending ? <p className="t-secondary">{assistantCopy.loading}</p> : null}
      {payments.data ? (
        <FormSection title={copy.card}>
          {card ? (
            <div className="form-row">
              <span data-hub-content>{copy.saved(card.label, card.last4, card.expires)}</span>
              <PendingButton className="button--plain" pending={busy === 'delete'} expecting="seconds" disabled={busy === 'save'} onClick={() => void remove()}>
                {copy.remove}
              </PendingButton>
            </div>
          ) : (
            <p className="assistant-row t-secondary" role={payments.data.reenter ? 'note' : undefined}>
              {payments.data.reenter ? copy.reenter : copy.none}
            </p>
          )}
        </FormSection>
      ) : null}
      {payments.data ? (
        <form onSubmit={(event) => void save(event)} autoComplete="off">
          <FormSection title={card ? copy.replace : copy.add} footer={copy.cardFooter}>
            <div className="form-row">
              <label htmlFor={ids.label}>{copy.label}</label>
              <input id={ids.label} type="text" value={form.label} onChange={set('label')} maxLength={40} autoComplete="off" />
            </div>
            <div className="form-row">
              <label htmlFor={ids.number}>{copy.number}</label>
              <input
                id={ids.number}
                type="text"
                inputMode="numeric"
                value={form.number}
                onChange={set('number')}
                maxLength={23}
                autoComplete="off"
                spellCheck={false}
                required
                aria-describedby={problem ? ids.problem : undefined}
              />
            </div>
            <div className="form-row">
              <label htmlFor={ids.expiry}>{copy.expiry}</label>
              <input id={ids.expiry} type="text" inputMode="numeric" value={form.expiry} onChange={set('expiry')} maxLength={9} autoComplete="off" required />
            </div>
            <div className="form-row">
              <label htmlFor={ids.holder}>{copy.holder}</label>
              <input id={ids.holder} type="text" value={form.holder} onChange={set('holder')} maxLength={80} autoComplete="off" />
            </div>
            <div className="form-row">
              <PendingButton type="submit" className="button--primary" pending={busy === 'save'} expecting="seconds" disabled={busy === 'delete' || !form.number.trim() || !form.expiry.trim()}>
                {copy.save}
              </PendingButton>
            </div>
          </FormSection>
        </form>
      ) : null}
      {problem ? (
        <p id={ids.problem} className="proposal-card__problem t-footnote" role="alert">
          {problem}
        </p>
      ) : null}
      {said ? (
        <p className="t-footnote t-secondary" role="status">
          {said}
        </p>
      ) : null}
    </AssistantPage>
  );
}
