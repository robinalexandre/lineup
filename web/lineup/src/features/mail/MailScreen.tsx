/**
 * Mails (Perso): what the assistant does to the user's emails by itself (docs/hub-api.md §25).
 * The rules it follows (each paused, resumed or deleted after a confirmation), the sender rules it
 * offers once a folder suggestion was accepted twice, and what it did in the last 30 days, each
 * undone in a tap when the mailbox can. The sentences and names inside are the hub's: text only.
 */

import { useQuery } from '@tanstack/react-query';
import { useRef, useState } from 'react';
import { Link } from 'react-router';
import {
  answerMailOffer,
  deleteMailRule,
  mailActivityQuery,
  mailRulesQuery,
  setMailRuleEnabled,
  undoMailAction,
  type MailAction,
  type MailOffer,
  type MailRule,
  type MailRules,
} from '../../api/mailAutomations';
import { newIdempotencyKey } from '../../api/client';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { Banner } from '../../design/components';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { offers as hubOffers } from '../../shared/assistant';
import { commonCopy } from '../../shared/copy';
import { agoAge, parseInstant, shortDate } from '../../shared/format';
import { useNow } from '../../shared/hooks';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { AssistantProblem, FormSection, assistantErrorText, sentenceCased } from '../settings/AssistantParts';
import { mailCopy as copy } from './copy';
import './mail.css';

export function MailScreen() {
  const toast = useToast();
  const optimistic = useOptimistic();
  const now = useNow(30_000);
  const rules = useQuery(mailRulesQuery(hub));
  const activity = useQuery(mailActivityQuery(hub));
  const [deleting, setDeleting] = useState<MailRule | null>(null);
  const [busy, setBusy] = useState<ReadonlySet<string>>(new Set());
  /** One key per offer answered, kept across a retry so the hub writes it once. */
  const keys = useRef(new Map<string, string>());
  const [answered, setAnswered] = useState<Record<string, boolean>>({});

  const failed = (error: unknown) => toast.show({ text: assistantErrorText(error, copy.off) });
  const refresh = () => Promise.all([rules.refetch(), activity.refetch()]);
  const working = async (id: string, work: () => Promise<void>) => {
    setBusy((current) => new Set(current).add(id));
    try {
      await work();
    } catch (error) {
      failed(error);
    } finally {
      setBusy((current) => {
        const next = new Set(current);
        next.delete(id);
        return next;
      });
    }
  };

  /** Pause or resume: the switch moves at once, a refusal puts it back and says why. */
  const toggle = async (rule: MailRule, enabled: boolean) => {
    const swap = (data: MailRules, next: MailRule): MailRules => ({ ...data, rules: data.rules.map((r) => (r.id === next.id ? next : r)) });
    const result = await optimistic(
      sentenceCased(rule.rule),
      {
        key: mailRulesQuery(hub).queryKey,
        apply: (data: MailRules) => swap(data, { ...rule, enabled }),
        send: () => setMailRuleEnabled(hub, rule.id, enabled),
        settle: (data, answer) => swap(data, answer.rule),
        rollback: (data) => swap(data, rule),
      },
      { reason: (error) => assistantErrorText(error, copy.off), action: enabled ? 'mail_rule_resume' : 'mail_rule_pause' },
    );
    if (result.ok) toast.show({ text: enabled ? copy.rules.resumed : copy.rules.pausedToast });
  };

  const remove = (rule: MailRule) =>
    working(rule.id, async () => {
      await deleteMailRule(hub, rule.id);
      toast.show({ text: copy.rules.deleted });
      await rules.refetch();
    });

  const answer = (offer: MailOffer, accept: boolean) =>
    working(offer.id, async () => {
      setAnswered((current) => ({ ...current, [offer.id]: accept }));
      const idempotencyKey = keys.current.get(offer.id) ?? newIdempotencyKey();
      keys.current.set(offer.id, idempotencyKey);
      await answerMailOffer(hub, offer.id, accept, idempotencyKey);
      keys.current.delete(offer.id);
      toast.show({ text: accept ? copy.offers.accepted : copy.offers.declined });
      await rules.refetch();
    });

  const undo = (action: MailAction) =>
    working(action.id, async () => {
      await undoMailAction(hub, action.id);
      toast.show({ text: copy.activity.undoneToast });
      await refresh();
    });

  const error = rules.error ?? activity.error;
  const data = rules.data;
  const actions = activity.data;

  return (
    <section className="settings assistant mail" aria-labelledby="mail-title">
      <header className="mail__header">
        <h1 className="t-large-title screen-title" id="mail-title">
          {copy.title}
        </h1>
        <p className="t-subheadline t-secondary">{copy.subtitle}</p>
      </header>
      {error ? <AssistantProblem text={assistantErrorText(error, copy.off)} onRetry={() => void refresh()} /> : null}
      {!error && (rules.isPending || activity.isPending) ? <p className="t-secondary">{copy.loading}</p> : null}
      {data && !data.applying ? (
        <Banner tone="amber" icon="warning">
          {copy.paused}{' '}
          {hubOffers('autonomy') ? (
            <Link className="mail__inline-link" to={paths.approvals()}>
              {copy.openApprovals}
            </Link>
          ) : null}
        </Banner>
      ) : null}
      {data && data.offers.length > 0 ? (
        <FormSection title={copy.offers.title} footer={copy.offers.footer}>
          {data.offers.map((offer) => (
            <div key={offer.id} className="assistant-row mail-offer" data-testid={`offer-${offer.id}`}>
              <div className="assistant-row__text">
                <p className="t-headline">{offer.question}</p>
              </div>
              <div className="assistant-row__actions">
                <PendingButton pending={busy.has(offer.id) && answered[offer.id] === false} expecting="seconds" disabled={busy.has(offer.id) && answered[offer.id] !== false} onClick={() => void answer(offer, false)}>
                  {copy.offers.never}
                </PendingButton>
                <PendingButton className="button--primary" pending={busy.has(offer.id) && answered[offer.id] === true} expecting="seconds" disabled={busy.has(offer.id) && answered[offer.id] !== true} onClick={() => void answer(offer, true)}>
                  {copy.offers.always}
                </PendingButton>
              </div>
            </div>
          ))}
        </FormSection>
      ) : null}
      {data ? (
        <FormSection title={copy.rules.title} footer={data.rules.length > 0 ? copy.rules.footer : undefined}>
          {data.rules.length === 0 ? (
            <div className="assistant-row">
              <div className="assistant-row__text">
                <p className="t-secondary">{copy.rules.empty}</p>
                <p className="t-footnote t-secondary">{copy.rules.emptyDetail}</p>
              </div>
            </div>
          ) : null}
          {data.rules.map((rule) => (
            <RuleRow
              key={rule.id}
              rule={rule}
              now={now}
              busy={busy.has(rule.id)}
              onToggle={(enabled) => void toggle(rule, enabled)}
              onDelete={() => setDeleting(rule)}
            />
          ))}
        </FormSection>
      ) : null}
      {actions ? (
        <FormSection title={copy.activity.title(actions.days)} footer={actions.activity.length > 0 ? copy.activity.footer : undefined}>
          {actions.activity.length === 0 ? <p className="assistant-row t-secondary">{copy.activity.empty(actions.days)}</p> : null}
          {actions.activity.map((action) => (
            <ActionRow key={action.id} action={action} now={now} busy={busy.has(action.id)} onUndo={() => void undo(action)} />
          ))}
        </FormSection>
      ) : null}
      {deleting ? (
        <ConfirmDialog
          title={copy.rules.deleteTitle}
          message={copy.rules.deleteMessage(deleting.rule)}
          confirm={copy.rules.delete}
          cancel={commonCopy.cancel}
          onCancel={() => setDeleting(null)}
          onConfirm={() => {
            const rule = deleting;
            setDeleting(null);
            void remove(rule);
          }}
        />
      ) : null}
    </section>
  );
}

function RuleRow({
  rule,
  now,
  busy,
  onToggle,
  onDelete,
}: {
  rule: MailRule;
  now: Date;
  busy: boolean;
  onToggle: (enabled: boolean) => void;
  onDelete: () => void;
}) {
  const created = parseInstant(rule.created_at);
  const lastAt = parseInstant(rule.last?.at ?? rule.last_used_at);
  const facts = [created ? copy.rules.since(shortDate(created, now)) : null, copy.rules.uses(rule.uses)].filter(Boolean);
  const switchId = `mail-rule-${rule.id}`;
  return (
    <div className={`assistant-row mail-rule${rule.enabled ? '' : ' mail-rule--paused'}`} data-testid={`rule-${rule.id}`}>
      <span className="mail-rule__symbol" aria-hidden="true">
        <Icon name={rule.kind === 'flag' ? 'bell' : 'folder'} size={16} />
      </span>
      <div className="assistant-row__text">
        <p className="t-headline">
          {sentenceCased(rule.rule)}
          {rule.enabled ? null : <span className="capsule mail-rule__paused">{copy.rules.pausedTag}</span>}
          {rule.proposes ? <span className="capsule mail-rule__paused">{copy.rules.proposesTag}</span> : null}
        </p>
        {rule.proposes ? <p className="t-footnote t-secondary">{copy.rules.proposesWhy}</p> : null}
        <p className="t-footnote t-secondary">{facts.join(' · ')}</p>
        {rule.last && lastAt ? (
          <p className="t-footnote t-secondary mail-rule__last">
            {copy.rules.last(rule.last.subject || copy.activity.noSubject, rule.last.from, agoAge(lastAt, now))}
          </p>
        ) : null}
      </div>
      <div className="assistant-row__actions mail-rule__actions">
        <label className="feature-row__switch" htmlFor={switchId}>
          <span className="t-subheadline">{copy.rules.enabled}</span>
          <input
            id={switchId}
            type="checkbox"
            role="switch"
            checked={rule.enabled}
            disabled={busy}
            aria-label={rule.rule}
            onChange={(event) => onToggle(event.target.checked)}
          />
        </label>
        <PendingButton className="button--plain assistant-row__destructive" pending={busy} onClick={onDelete}>
          {copy.rules.delete}
        </PendingButton>
      </div>
    </div>
  );
}

function ActionRow({ action, now, busy, onUndo }: { action: MailAction; now: Date; busy: boolean; onUndo: () => void }) {
  const at = parseInstant(action.at);
  const undone = Boolean(action.undone_at);
  return (
    <div className={`assistant-row mail-action${undone ? ' mail-action--undone' : ''}`} data-testid={`action-${action.id}`}>
      <span className="mail-rule__symbol" aria-hidden="true">
        <Icon name={action.kind === 'flag' ? 'bell' : 'folder'} size={16} />
      </span>
      <div className="assistant-row__text">
        <p className="t-headline mail-action__subject">{action.subject || copy.activity.noSubject}</p>
        <p className="t-footnote t-secondary">{action.from}</p>
        <p className="t-footnote">
          {action.done}
          {at ? <span className="t-secondary"> · {agoAge(at, now)}</span> : null}
          {undone ? <span className="capsule mail-action__undone">{copy.activity.undone}</span> : null}
        </p>
      </div>
      {action.undoable ? (
        <div className="assistant-row__actions">
          <PendingButton pending={busy} expecting="seconds" onClick={onUndo}>
            {copy.activity.undo}
          </PendingButton>
        </div>
      ) : null}
    </div>
  );
}
