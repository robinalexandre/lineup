/**
 * Relances: whether the assistant follows up the emails and how long it waits by default, then every
 * follow-up with where it stands; an open one's day moves, and it can be dropped. Names and
 * subjects come from the emails: React renders them as text, never as markup.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import {
  CLOSED_STATUSES,
  FOLLOWUP_DAYS,
  changeFollowUp,
  followUpSettingsQuery,
  followUpsQuery,
  updateFollowUpSettings,
  type FollowUp,
  type FollowUpChange,
  type FollowUpSettings,
} from '../../api/followups';
import { hub } from '../../api/hub';
import { ConfirmDialog, Dialog } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { assistantCopy, followUpsCopy as copy } from './copy';
import { FormSection, AssistantPage, AssistantProblem, NumberRow, SwitchRow, assistantErrorText, shortDay } from './AssistantParts';

export function statusText(item: FollowUp): string {
  switch (item.status) {
    case 'waiting_send':
      return copy.status.waiting_send(item.days);
    case 'waiting_reply':
      return copy.status.waiting_reply(item.due ? shortDay(item.due) : '');
    case 'asked':
    case 'answered':
    case 'drafted':
    case 'dropped':
      return copy.status[item.status];
    default:
      return copy.status.unknown;
  }
}

const who = (item: FollowUp) => item.name ?? item.to;

export function FollowUpsScreen() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const settings = useQuery(followUpSettingsQuery(hub));
  const list = useQuery(followUpsQuery(hub));
  const [moving, setMoving] = useState<FollowUp | null>(null);
  const [dropping, setDropping] = useState<FollowUp | null>(null);

  const failed = (error: unknown) => toast.show({ text: assistantErrorText(error, copy.off) });

  const reason = (error: unknown) => assistantErrorText(error, copy.off);

  const update = async (change: Partial<FollowUpSettings>) => {
    const before = settings.data;
    const undo = Object.fromEntries(Object.keys(change).map((field) => [field, before?.[field as keyof FollowUpSettings]]));
    await optimistic(
      assistantCopy.followUps,
      {
        key: followUpSettingsQuery(hub).queryKey,
        apply: (data: FollowUpSettings) => ({ ...data, ...change }),
        send: () => updateFollowUpSettings(hub, change),
        settle: (_data, answer) => answer,
        rollback: (data) => ({ ...data, ...undo }),
      },
      { reason },
    );
  };

  /** "Changer le jour": the dialog closes and the row shows its new day at once. */
  const move = async (item: FollowUp, body: FollowUpChange) => {
    const swap = (data: { followups: FollowUp[] }, next: FollowUp) => ({
      ...data,
      followups: data.followups.map((entry) => (entry.id === next.id ? next : entry)),
    });
    const result = await optimistic(
      who(item),
      {
        key: followUpsQuery(hub).queryKey,
        apply: (data: { followups: FollowUp[] }) => swap(data, { ...item, ...body }),
        send: () => changeFollowUp(hub, item.id, body),
        settle: (data, answer) => swap(data, answer.followup),
        rollback: (data) => swap(data, item),
      },
      { reason },
    );
    if (result.ok) toast.show({ text: copy.moved });
  };

  const change = async (item: FollowUp, body: FollowUpChange, done: string): Promise<boolean> => {
    try {
      const { followup } = await changeFollowUp(hub, item.id, body);
      queryClient.setQueryData(followUpsQuery(hub).queryKey, (old) =>
        old ? { followups: old.followups.map((entry) => (entry.id === followup.id ? followup : entry)) } : old,
      );
      toast.show({ text: done });
      return true;
    } catch (error) {
      failed(error);
      return false;
    }
  };

  const [droppingId, setDroppingId] = useState<FollowUp['id'] | null>(null);
  const error = settings.error ?? list.error;
  const followUps = list.data?.followups ?? [];
  const open = followUps.filter((item) => !CLOSED_STATUSES.includes(item.status));
  const closed = followUps.filter((item) => CLOSED_STATUSES.includes(item.status));

  return (
    <AssistantPage title={assistantCopy.followUps}>
      {error ? (
        <AssistantProblem
          text={assistantErrorText(error, copy.off)}
          onRetry={() => {
            void settings.refetch();
            void list.refetch();
          }}
        />
      ) : null}
      {!error && (settings.isPending || list.isPending) ? <p className="t-secondary">{assistantCopy.loading}</p> : null}
      {settings.data ? (
        <FormSection footer={settings.data.enabled ? copy.footer : copy.footerOff}>
          <SwitchRow label={copy.enabled} checked={settings.data.enabled} onChange={(enabled) => void update({ enabled })} />
          <NumberRow
            label={copy.defaultDays}
            value={settings.data.default_days}
            min={FOLLOWUP_DAYS.min}
            max={FOLLOWUP_DAYS.max}
            format={copy.days}
            onChange={(days) => void update({ default_days: days })}
          />
        </FormSection>
      ) : null}
      {list.data ? (
        <>
          <FormSection title={copy.open}>
            {open.length === 0 ? <p className="assistant-row t-secondary">{copy.empty}</p> : null}
            {open.map((item) => (
              <FollowUpRow key={item.id} item={item} dropping={droppingId === item.id} onMove={() => setMoving(item)} onDrop={() => setDropping(item)} />
            ))}
          </FormSection>
          {closed.length > 0 ? (
            <FormSection title={copy.closed} footer={copy.closedFooter}>
              {closed.map((item) => (
                <FollowUpRow key={item.id} item={item} />
              ))}
            </FormSection>
          ) : null}
        </>
      ) : null}
      {moving ? (
        <MoveDialog
          item={moving}
          onClose={() => setMoving(null)}
          onSave={async (body) => {
            const item = moving;
            setMoving(null);
            await move(item, body);
          }}
        />
      ) : null}
      {dropping ? (
        <ConfirmDialog
          title={copy.dropTitle(who(dropping))}
          message={copy.dropMessage}
          confirm={copy.drop}
          cancel={commonCopy.cancel}
          onCancel={() => setDropping(null)}
          onConfirm={() => {
            const item = dropping;
            setDropping(null);
            setDroppingId(item.id);
            void change(item, { status: 'dropped' }, copy.dropped).finally(() => setDroppingId(null));
          }}
        />
      ) : null}
    </AssistantPage>
  );
}

function FollowUpRow({ item, dropping = false, onMove, onDrop }: { item: FollowUp; dropping?: boolean; onMove?: () => void; onDrop?: () => void }) {
  return (
    <div className="assistant-row" data-testid={`followup-${item.id}`}>
      <div className="assistant-row__text">
        <p className="t-headline">{who(item)}</p>
        <p className="t-subheadline t-secondary">{item.subject}</p>
        <p className={`t-footnote ${item.status === 'asked' ? 'assistant-row__pending' : 't-secondary'}`}>{statusText(item)}</p>
      </div>
      {onMove && onDrop ? (
        <div className="assistant-row__actions" role="group" aria-label={assistantCopy.actions(who(item))}>
          <button type="button" className="button button--plain" onClick={onMove}>
            {copy.move}
          </button>
          <PendingButton className="button--plain assistant-row__destructive" pending={dropping} onClick={onDrop}>
            {copy.drop}
          </PendingButton>
        </div>
      ) : null}
    </div>
  );
}

/** A day once the email is sent (from today on), else the days the assistant waits after it. */
function MoveDialog({ item, onClose, onSave }: { item: FollowUp; onClose: () => void; onSave: (change: FollowUpChange) => Promise<void> }) {
  const sent = item.sent_at !== null;
  const today = new Date();
  const todayKey = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}`;
  const [day, setDay] = useState(item.due && item.due >= todayKey ? item.due : todayKey);
  const [days, setDays] = useState(item.days);
  const [busy, setBusy] = useState(false);

  const save = async () => {
    setBusy(true);
    await onSave(sent ? { due: day } : { days });
    setBusy(false);
  };

  return (
    <Dialog
      title={copy.move}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <button type="button" className="button button--primary" onClick={() => void save()} disabled={busy || (sent && !day)}>
            {copy.save}
          </button>
        </>
      }
    >
      <div className="dialog-form">
        <p className="t-headline">{who(item)}</p>
        <p className="t-subheadline t-secondary">{item.subject}</p>
        <FormSection footer={sent ? copy.moveFooter : copy.moveFooterUnsent}>
          {sent ? (
            <div className="form-row">
              <label htmlFor="followup-day">{copy.moveDay}</label>
              <input id="followup-day" type="date" className="assistant__select" min={todayKey} value={day} onChange={(event) => setDay(event.target.value)} data-autofocus />
            </div>
          ) : (
            <NumberRow label={copy.moveWait} value={days} min={FOLLOWUP_DAYS.min} max={FOLLOWUP_DAYS.max} format={copy.days} onChange={setDays} />
          )}
        </FormSection>
      </div>
    </Dialog>
  );
}
