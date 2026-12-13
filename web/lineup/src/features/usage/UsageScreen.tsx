/**
 * Réglages › Bilan d’usage (docs/hub-api.md §35): what the apps counted of their own use, kept on
 * the user's hub: the screens and actions most and least used, the slow loads, whether a
 * notification led to its screen. Names, counts and durations only. The retention, erasing it
 * all and turning it off are here too.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { switchFeature } from '../../api/features';
import { hub } from '../../api/hub';
import {
  RETENTION_OPTIONS,
  SUMMARY_DAYS,
  clearUsage,
  setRetention,
  usageSettingsQuery,
  usageSummaryQuery,
  type Counted,
  type UsageSettings,
  type UsageSummary,
} from '../../api/usage';
import { ConfirmDialog } from '../../design/Dialog';
import { refreshAbout } from '../../shared/AboutProvider';
import { EmptyState } from '../../design/components';
import { number, parseInstant, shortDate } from '../../shared/format';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem, FormSection, SwitchRow, assistantErrorText } from '../settings/AssistantParts';
import { usageCopy as copy, usageLabel } from './copy';
import './usage.css';

const seconds = (ms: number) => `${number(ms / 1000, 1)} s`;

function Ranking({ title, rows, footer }: { title: string; rows: Counted[]; footer?: string }) {
  return (
    <FormSection title={title} footer={footer}>
      {rows.length === 0 ? <p className="assistant-row t-secondary">{copy.noneYet}</p> : null}
      {rows.map((row) => (
        <div key={row.name} className="assistant-row usage-row">
          <span className="t-subheadline">{usageLabel(row.name)}</span>
          <span className="t-subheadline t-secondary usage-row__count">{copy.count(row.count)}</span>
        </div>
      ))}
    </FormSection>
  );
}

function Summary({ summary }: { summary: UsageSummary }) {
  const since = parseInstant(summary.first_event_at);
  return (
    <>
      <FormSection footer={since ? copy.eventsSince(summary.events, shortDate(since)) : undefined}>
        <p className="assistant-row t-secondary">{copy.lastDays(summary.days)}</p>
      </FormSection>
      <h2 className="t-title-3 usage-heading">{copy.screens}</h2>
      <Ranking title={copy.most} rows={summary.screens.most} />
      <Ranking title={copy.least} rows={summary.screens.least} footer={copy.leastFooter} />
      <h2 className="t-title-3 usage-heading">{copy.actions}</h2>
      <Ranking title={copy.most} rows={summary.actions.most} />
      <Ranking title={copy.least} rows={summary.actions.least} />
      <FormSection title={copy.slow} footer={copy.slowFooter}>
        {summary.slow.length === 0 ? <p className="assistant-row t-secondary">{copy.slowEmpty}</p> : null}
        {summary.slow.map((row) => (
          <div key={row.name} className="assistant-row">
            <div className="assistant-row__text">
              <p className="t-subheadline">{usageLabel(row.name)}</p>
              <p className="t-footnote t-secondary">{copy.slowLine(row.count, seconds(row.median_ms), seconds(row.p90_ms))}</p>
            </div>
          </div>
        ))}
      </FormSection>
      <FormSection title={copy.notifications} footer={copy.notificationsFooter}>
        {summary.notifications.length === 0 ? <p className="assistant-row t-secondary">{copy.notificationsEmpty}</p> : null}
        {summary.notifications.map((row) => (
          <div key={row.name} className="assistant-row">
            <div className="assistant-row__text">
              <p className="t-subheadline">{usageLabel(row.name)}</p>
              <p className="t-footnote t-secondary">{copy.notificationLine(row.opened, row.followed)}</p>
            </div>
          </div>
        ))}
      </FormSection>
    </>
  );
}

function Retention({ settings }: { settings: UsageSettings }) {
  const id = useId();
  const optimistic = useOptimistic();
  const key = usageSettingsQuery(hub).queryKey;
  const options = settings.retention_options.length > 0 ? settings.retention_options : [...RETENTION_OPTIONS];
  const change = (days: number) =>
    optimistic(
      copy.retentionNotSaved,
      {
        key,
        apply: (data: UsageSettings) => ({ ...data, retention_days: days }),
        send: () => setRetention(hub, days),
        settle: (_data: UsageSettings, answer: UsageSettings) => answer,
      },
      { reason: (error) => assistantErrorText(error, copy.off) },
    );
  return (
    <div className="form-row">
      <label htmlFor={id}>{copy.keepFor}</label>
      <select
        id={id}
        className="assistant__select"
        value={settings.retention_days}
        onChange={(event) => void change(Number(event.target.value))}
      >
        {options.map((days) => (
          <option key={days} value={days}>
            {copy.days(days)}
          </option>
        ))}
      </select>
    </div>
  );
}

export function UsageScreen() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const windowId = useId();
  const [days, setDays] = useState<number>(30);
  const [confirming, setConfirming] = useState<'clear' | 'off' | null>(null);
  const [busy, setBusy] = useState(false);
  const settings = useQuery(usageSettingsQuery(hub));
  const summary = useQuery(usageSummaryQuery(hub, days));

  const error = settings.error ?? summary.error;
  const retry = () => {
    void settings.refetch();
    void summary.refetch();
  };

  const erase = async () => {
    if (busy) return;
    setBusy(true);
    try {
      await clearUsage(hub);
      await queryClient.invalidateQueries({ queryKey: ['usage'] });
      toast.show({ text: copy.cleared });
    } catch (failure) {
      toast.show({ text: assistantErrorText(failure, copy.off) });
    } finally {
      setBusy(false);
      setConfirming(null);
    }
  };

  const turnOff = async () => {
    if (busy) return;
    setBusy(true);
    try {
      await switchFeature(hub, 'usage_analytics', false);
      toast.show({ text: copy.turnedOff });
      await refreshAbout(queryClient);
    } catch (failure) {
      toast.show({ text: assistantErrorText(failure, copy.off) });
    } finally {
      setBusy(false);
      setConfirming(null);
    }
  };

  return (
    <AssistantPage title={copy.title}>
      <p className="t-subheadline t-secondary usage-intro">{copy.intro}</p>
      {error ? <AssistantProblem text={assistantErrorText(error, copy.off)} onRetry={retry} /> : null}
      {!error && (summary.isPending || settings.isPending) ? <p className="t-secondary">{copy.loading}</p> : null}
      <div className="form-section">
        <div className="form-card">
          <div className="form-row">
            <label htmlFor={windowId}>{copy.window}</label>
            <select id={windowId} className="assistant__select" value={days} onChange={(event) => setDays(Number(event.target.value))}>
              {SUMMARY_DAYS.map((option) => (
                <option key={option} value={option}>
                  {copy.days(option)}
                </option>
              ))}
            </select>
          </div>
        </div>
      </div>
      {summary.data && summary.data.events === 0 ? (
        <>
          <h2 className="t-title-3 usage-heading">{copy.emptyTitle}</h2>
          <EmptyState>{copy.emptyBody}</EmptyState>
        </>
      ) : null}
      {summary.data && summary.data.events > 0 ? <Summary summary={summary.data} /> : null}
      {settings.data ? (
        <FormSection title={copy.keep} footer={copy.keepFooter}>
          <Retention settings={settings.data} />
          <div className="form-row">
            <button type="button" className="button button--destructive" onClick={() => setConfirming('clear')}>
              {copy.clear}
            </button>
          </div>
        </FormSection>
      ) : null}
      <FormSection footer={copy.switchFooter}>
        <SwitchRow label={copy.switchLabel} checked onChange={() => setConfirming('off')} />
      </FormSection>
      {confirming === 'clear' ? (
        <ConfirmDialog
          title={copy.clearTitle}
          message={copy.clearMessage}
          confirm={copy.clearConfirm}
          cancel={copy.cancel}
          onConfirm={() => void erase()}
          onCancel={() => setConfirming(null)}
        />
      ) : null}
      {confirming === 'off' ? (
        <ConfirmDialog
          title={copy.turnOffTitle}
          message={copy.turnOffMessage}
          confirm={copy.turnOffConfirm}
          cancel={copy.cancel}
          onConfirm={() => void turnOff()}
          onCancel={() => setConfirming(null)}
        />
      ) : null}
    </AssistantPage>
  );
}
