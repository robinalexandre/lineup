/**
 * Autorisations (standing approvals): whether they apply and after how many approvals the assistant
 * asks, the active grants (each taken back), the kinds of writes being counted, and those the
 * user said no to, which can be granted from here. The names inside a rule are the user's:
 * text only.
 */

import { useQuery } from '@tanstack/react-query';
import { useRef, useState } from 'react';
import {
  THRESHOLD,
  autonomyQuery,
  grantStanding,
  patternKey,
  revokeStanding,
  updateAutonomySettings,
  type Autonomy,
  type AutonomySettings,
  type DeclinedPattern,
  type StandingGrant,
} from '../../api/autonomy';
import { newIdempotencyKey } from '../../api/client';
import { hub } from '../../api/hub';
import { ConfirmDialog } from '../../design/Dialog';
import { commonCopy } from '../../shared/copy';
import { agoAge, parseInstant } from '../../shared/format';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { approvalsCopy as copy, assistantCopy } from './copy';
import { FormSection, AssistantPage, AssistantProblem, NumberRow, SwitchRow, assistantErrorText, sentenceCased } from './AssistantParts';

function uses(grant: StandingGrant, now: Date): string {
  if (grant.uses === 0) return copy.usesNone;
  const last = parseInstant(grant.last_used_at);
  return copy.uses(grant.uses, last ? agoAge(last, now) : '');
}

export function ApprovalsScreen() {
  const toast = useToast();
  const optimistic = useOptimistic();
  const query = useQuery(autonomyQuery(hub));
  const [revoking, setRevoking] = useState<StandingGrant | null>(null);
  const [granting, setGranting] = useState<DeclinedPattern | null>(null);
  /** One key per pattern granted, kept across a retry so the hub writes it once. */
  const keys = useRef(new Map<string, string>());
  const now = new Date();
  const key = autonomyQuery(hub).queryKey;

  const failed = (error: unknown) => toast.show({ text: assistantErrorText(error, copy.off) });

  const update = async (change: Partial<AutonomySettings>) => {
    const before = query.data?.settings;
    const undo = Object.fromEntries(Object.keys(change).map((field) => [field, before?.[field as keyof AutonomySettings]]));
    await optimistic(
      assistantCopy.approvals,
      {
        key,
        apply: (data: Autonomy) => ({ ...data, settings: { ...data.settings, ...change } }),
        send: () => updateAutonomySettings(hub, change),
        settle: (data, settings) => ({ ...data, settings }),
        rollback: (data) => ({ ...data, settings: { ...data.settings, ...undo } }),
      },
      { reason: (error) => assistantErrorText(error, copy.off) },
    );
  };

  const revoke = async (grant: StandingGrant) => {
    try {
      await revokeStanding(hub, grant.id);
      toast.show({ text: copy.revoked });
      await query.refetch();
    } catch (error) {
      failed(error);
    }
  };

  const grant = async (pattern: DeclinedPattern) => {
    const id = patternKey(pattern.tool, pattern.pattern);
    const idempotencyKey = keys.current.get(id) ?? newIdempotencyKey();
    keys.current.set(id, idempotencyKey);
    try {
      await grantStanding(hub, pattern.tool, pattern.pattern, idempotencyKey);
      keys.current.delete(id);
      toast.show({ text: copy.granted });
      await query.refetch();
    } catch (error) {
      failed(error);
    }
  };

  const data = query.data;

  return (
    <AssistantPage title={assistantCopy.approvals}>
      {query.error ? <AssistantProblem text={assistantErrorText(query.error, copy.off)} onRetry={() => void query.refetch()} /> : null}
      {!query.error && query.isPending ? <p className="t-secondary">{assistantCopy.loading}</p> : null}
      {data ? (
        <>
          <FormSection footer={copy.explainer}>
            <SwitchRow label={copy.enabled} checked={data.settings.enabled} onChange={(enabled) => void update({ enabled })} />
            <NumberRow
              label={copy.threshold}
              value={data.settings.threshold}
              min={THRESHOLD.min}
              max={THRESHOLD.max}
              format={copy.thresholdValue}
              onChange={(threshold) => void update({ threshold })}
            />
          </FormSection>
          <FormSection title={copy.grants}>
            {data.grants.length === 0 ? <p className="assistant-row t-secondary">{copy.grantsEmpty}</p> : null}
            {data.grants.map((item) => (
              <div key={item.id} className="assistant-row" data-testid={`grant-${item.id}`}>
                <div className="assistant-row__text">
                  <p className="t-headline">{sentenceCased(item.rule)}</p>
                  <p className="t-subheadline t-secondary">{item.label}</p>
                  <p className="t-footnote t-secondary">{uses(item, now)}</p>
                </div>
                <div className="assistant-row__actions">
                  <button type="button" className="button button--plain assistant-row__destructive" onClick={() => setRevoking(item)}>
                    {copy.revoke}
                  </button>
                </div>
              </div>
            ))}
          </FormSection>
          {data.counting.length > 0 ? (
            <FormSection title={copy.counting} footer={copy.countingFooter}>
              {data.counting.map((item) => (
                <div key={patternKey(item.tool, item.pattern)} className="assistant-row">
                  <div className="assistant-row__text">
                    <p className="t-headline">{sentenceCased(item.rule)}</p>
                    <p className="t-footnote t-secondary">
                      {item.asked ? copy.asked : copy.count(Math.min(item.count, data.settings.threshold), data.settings.threshold)}
                    </p>
                  </div>
                </div>
              ))}
            </FormSection>
          ) : null}
          {data.declined.length > 0 ? (
            <FormSection title={copy.declined} footer={copy.declinedFooter}>
              {data.declined.map((item) => (
                <div key={patternKey(item.tool, item.pattern)} className="assistant-row">
                  <div className="assistant-row__text">
                    <p className="t-headline">{sentenceCased(item.rule)}</p>
                  </div>
                  <div className="assistant-row__actions">
                    <button type="button" className="button button--plain" onClick={() => setGranting(item)}>
                      {copy.grant}
                    </button>
                  </div>
                </div>
              ))}
            </FormSection>
          ) : null}
        </>
      ) : null}
      {revoking ? (
        <ConfirmDialog
          title={copy.revokeTitle}
          message={copy.revokeMessage(revoking.rule)}
          confirm={copy.revoke}
          cancel={commonCopy.cancel}
          onCancel={() => setRevoking(null)}
          onConfirm={() => {
            const item = revoking;
            setRevoking(null);
            void revoke(item);
          }}
        />
      ) : null}
      {granting ? (
        <ConfirmDialog
          title={copy.grantTitle}
          message={copy.grantMessage(granting.rule)}
          confirm={copy.grant}
          cancel={commonCopy.cancel}
          destructive={false}
          onCancel={() => setGranting(null)}
          onConfirm={() => {
            const item = granting;
            setGranting(null);
            void grant(item);
          }}
        />
      ) : null}
    </AssistantPage>
  );
}
