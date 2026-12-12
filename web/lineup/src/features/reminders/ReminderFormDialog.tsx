/**
 * "Nouveau rappel" and "Modifier le rappel" (DESIGN §6.5, the native `ReminderFormView`):
 * title, when, repetition, until, space, group, details; the folder and the computer are
 * shown and kept. A `412` puts the latest version in the form and keeps the draft beside it,
 * each changed value with "Reprendre" (DESIGN §10: no overwrite button). A dirty draft asks
 * before it is dropped. The form waits for the hub's answer; when the hub cannot be reached it
 * goes to the outbox, and the form closes with the reminder shown as it will be.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useMemo, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { getReminder, reminderRequests, type Reminder } from '../../api/reminders';
import type { Space } from '../../api/types';
import { Banner } from '../../design/components';
import { ConfirmDialog, Dialog, FieldProblem as Problem } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { number } from '../../shared/format';
import { sendOrQueue } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { remindersCopy as copy } from './copy';
import {
  DETAILS_LIMIT,
  draftForm,
  draftFrom,
  draftProblems,
  draftRepeat,
  fieldMessage,
  GROUP_LIMIT,
  newDraft,
  parseClock,
  provisionalReminder,
  ReminderText,
  repeatText,
  TITLE_LIMIT,
  weekdayFromMonday,
  weekdayLetter,
  weekdayName,
  type DraftField,
  type ReminderDraft,
  type RepeatChoice,
} from './remindersModel';
import { putReminder } from './useReminders';

/** The parts of a draft "Reprendre" puts back one by one after a `412`. */
const PARTS = ['title', 'when', 'repeat', 'until', 'space', 'group', 'details'] as const;
type Part = (typeof PARTS)[number];

function partValue(draft: ReminderDraft, part: Part, text: ReminderText): string {
  switch (part) {
    case 'title':
      return draft.title.trim();
    case 'when':
      return text.moment({ day: draft.start, time: draft.hasTime ? parseClock(draft.time) : null });
    case 'repeat':
      return [repeatText(draftRepeat(draft)) ?? copy.form.never, ...(draftRepeat(draft).kind === 'never' ? [] : draft.times)].join(' · ');
    case 'until':
      return draft.hasUntil ? text.dayAndMonth(draft.until) : copy.form.draftEmpty;
    case 'space':
      return draft.space === 'pro' ? commonCopy.space.pro : commonCopy.space.perso;
    case 'group':
      return draft.group.trim() || copy.form.groupPlaceholder;
    case 'details':
      return draft.details.trim() || copy.form.draftEmpty;
  }
}

function partLabel(part: Part): string {
  return copy.form[part];
}

function takePart(into: ReminderDraft, from: ReminderDraft, part: Part): ReminderDraft {
  switch (part) {
    case 'title':
      return { ...into, title: from.title };
    case 'when':
      return { ...into, start: from.start, hasTime: from.hasTime, time: from.time };
    case 'repeat':
      return {
        ...into,
        choice: from.choice,
        customMode: from.customMode,
        customDays: from.customDays,
        interval: from.interval,
        times: from.times,
        unknownEvery: from.unknownEvery,
      };
    case 'until':
      return { ...into, hasUntil: from.hasUntil, until: from.until };
    case 'space':
      return { ...into, space: from.space };
    case 'group':
      return { ...into, group: from.group };
    case 'details':
      return { ...into, details: from.details };
  }
}

export function ReminderFormDialog({
  reminder,
  space = 'perso',
  title = '',
  groups,
  now,
  onClose,
  onSaved,
}: {
  reminder?: Reminder;
  space?: Space;
  /** A new reminder's title, prefilled (a dream's proposal, an idea); the user saves it. */
  title?: string;
  groups: string[];
  now: Date;
  onClose: () => void;
  /** `queued`: the hub could not be reached, the form waits in the outbox. */
  onSaved: (reminder: Reminder, queued: boolean) => void;
}) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const text = useMemo(() => new ReminderText(now), [now]);
  const [original, setOriginal] = useState<Reminder | undefined>(reminder);
  const [initial] = useState(() => (reminder ? draftFrom(reminder, text.today) : { ...newDraft(text.today, space), title }));
  const [draft, setDraft] = useState<ReminderDraft>(initial);
  const [theirs, setTheirs] = useState<ReminderDraft | null>(null);
  const [showsProblems, setShowsProblems] = useState(false);
  const [serverProblems, setServerProblems] = useState<Partial<Record<DraftField, string>>>({});
  const [general, setGeneral] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [asksDiscard, setAsksDiscard] = useState(false);
  const key = useRef(newIdempotencyKey());
  const ids = { title: useId(), start: useId(), time: useId(), until: useId(), repeat: useId(), group: useId(), details: useId(), interval: useId() };

  const isNew = original === undefined;
  const dirty = JSON.stringify(draft) !== JSON.stringify(initial) || theirs !== null;
  const problems = { ...(showsProblems ? draftProblems(draft) : {}), ...serverProblems };
  const update = (change: Partial<ReminderDraft>) => setDraft((current) => ({ ...current, ...change }));

  const differences = theirs
    ? PARTS.filter((part) => partValue(theirs, part, text) !== partValue(initial, part, text) && partValue(theirs, part, text) !== partValue(draft, part, text))
    : [];

  const close = () => (dirty ? setAsksDiscard(true) : onClose());

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    setShowsProblems(true);
    setServerProblems({});
    setGeneral(null);
    if (Object.keys(draftProblems(draft)).length > 0 || saving) return;
    setSaving(true);
    try {
      const form = draftForm(draft);
      const request = original ? reminderRequests.update(original.id, form, original.rev) : reminderRequests.create(form, key.current);
      const sent = await sendOrQueue<{ reminder: Reminder }>(request, form.title, [['reminders'], ['overview']]);
      if ('queued' in sent) {
        // Offline: the form closes and the reminder shows as it will be once the hub has it.
        const shown = provisionalReminder(form, original, key.current);
        putReminder(queryClient, shown.id, shown);
        toast.show({ text: commonCopy.state.queued(form.title) });
        onSaved(shown, true);
        return;
      }
      putReminder(queryClient, original?.id ?? sent.answer.reminder.id, sent.answer.reminder);
      toast.show({ text: isNew ? copy.toast.created : copy.toast.saved });
      onSaved(sent.answer.reminder, false);
    } catch (error) {
      if (!isHubError(error)) throw error;
      if (error.code === 'changed_elsewhere' && original) {
        setGeneral(errorMessage(error));
        const current = error.current<Reminder>() ?? (await getReminder(hub, original.id).catch(() => null))?.reminder;
        if (current) {
          // The form shows the latest version and saves on top of its `rev`; what was typed waits beside it.
          setTheirs(draft);
          setDraft(draftFrom(current, text.today));
          setOriginal(current);
          putReminder(queryClient, current.id, current);
        }
      } else if (error.code === 'invalid') {
        const field = error.field === 'every' ? 'times' : error.field;
        const known = ['title', 'on', 'until', 'times', 'group', 'details'].includes(field ?? '');
        const message = fieldMessage(error.field) ?? error.detail;
        if (known) setServerProblems({ [field as DraftField]: message });
        else setGeneral(message);
      } else {
        setGeneral(errorMessage(error));
      }
    } finally {
      setSaving(false);
    }
  };

  const repeating = draftRepeat(draft).kind !== 'never';
  const startDay = weekdayName(weekdayFromMonday(draft.start));
  const suggestions = groups.filter((group) => group !== draft.group.trim());

  const choices: { value: RepeatChoice; label: string }[] = [
    { value: 'never', label: copy.form.never },
    { value: 'daily', label: copy.form.daily },
    { value: 'weekdays', label: copy.form.weekdays },
    { value: 'startWeekday', label: copy.form.weeklyOn(startDay) },
    { value: 'monthly', label: copy.form.monthly },
    { value: 'custom', label: copy.form.custom },
    ...(draft.unknownEvery ? [{ value: 'asIs' as const, label: draft.unknownEvery }] : []),
  ];

  return (
    <>
      <Dialog
        title={isNew ? copy.form.newTitle : copy.form.editTitle}
        onClose={close}
        footer={
          <>
            <button type="button" className="button" onClick={close}>
              {copy.form.cancel}
            </button>
            <button type="submit" form="reminder-form" className="button button--primary" disabled={saving}>
              {copy.form.save}
            </button>
          </>
        }
      >
        <form id="reminder-form" className="dialog-form" onSubmit={save} noValidate>
          {general ? (
            <Banner tone={theirs ? 'amber' : 'red'} icon="warning">
              {general}
            </Banner>
          ) : null}

          {differences.length > 0 && theirs ? (
            <section aria-labelledby="reminder-draft-title">
              <h3 className="t-section-header form-section-title" id="reminder-draft-title">
                {copy.form.draft}
              </h3>
              <ul className="form-card">
                {differences.map((part) => (
                  <li key={part} className="form-row">
                    <span className="draft-part">
                      <span className="t-subheadline">{partLabel(part)}</span>
                      <span>{partValue(theirs, part, text)}</span>
                    </span>
                    <button
                      type="button"
                      className="button button--plain"
                      aria-label={`${copy.form.draftTake} ${partLabel(part).toLowerCase()}`}
                      onClick={() => setDraft((current) => takePart(current, theirs, part))}
                    >
                      {copy.form.draftTake}
                    </button>
                  </li>
                ))}
              </ul>
              <p className="t-subheadline form-footnote">{copy.form.draftFooter}</p>
            </section>
          ) : null}

          <div className="form-card">
            <div className="form-field">
              <label className="visually-hidden" htmlFor={ids.title}>
                {copy.form.title}
              </label>
              <input
                id={ids.title}
                className="form-input form-input--title"
                placeholder={copy.form.title}
                value={draft.title}
                maxLength={TITLE_LIMIT}
                onChange={(event) => update({ title: event.target.value.replace(/[\r\n]/g, '') })}
                aria-invalid={problems.title ? true : undefined}
                data-autofocus={isNew ? true : undefined}
              />
              <Problem text={problems.title} />
            </div>
          </div>

          <FormSection title={copy.form.when}>
            <div className="form-row">
              <label htmlFor={ids.start}>
                <Icon name="calendar" size={14} />
                {copy.form.start}
              </label>
              <input
                id={ids.start}
                type="date"
                className="field__input"
                value={draft.start}
                onChange={(event) => update({ start: event.target.value })}
                aria-invalid={problems.on ? true : undefined}
              />
            </div>
            <Problem text={problems.on} />
            <div className="form-row">
              <label className="form-toggle">
                <input type="checkbox" checked={draft.hasTime} onChange={(event) => update({ hasTime: event.target.checked })} />
                <Icon name="snooze" size={14} />
                {copy.form.time}
              </label>
              {draft.hasTime ? (
                <input
                  id={ids.time}
                  type="time"
                  aria-label={copy.form.time}
                  className="field__input"
                  value={draft.time}
                  onChange={(event) => update({ time: event.target.value })}
                />
              ) : null}
            </div>
            <div className="form-row">
              <label className="form-toggle">
                <input type="checkbox" checked={draft.hasUntil} onChange={(event) => update({ hasUntil: event.target.checked, until: draft.until < draft.start ? draft.start : draft.until })} />
                <Icon name="calendar" size={14} />
                {copy.form.until}
              </label>
              {draft.hasUntil ? (
                <input
                  id={ids.until}
                  type="date"
                  aria-label={copy.form.until}
                  className="field__input"
                  min={draft.start}
                  value={draft.until}
                  onChange={(event) => update({ until: event.target.value })}
                  aria-invalid={problems.until ? true : undefined}
                />
              ) : null}
            </div>
            <Problem text={problems.until} />
          </FormSection>

          <FormSection title={copy.form.repeat} footer={repeating ? (repeatText(draftRepeat(draft)) ?? undefined) : undefined}>
            <div className="form-row">
              <label htmlFor={ids.repeat}>
                <Icon name="repeat" size={14} />
                {copy.form.repeat}
              </label>
              <select
                id={ids.repeat}
                className="field__input"
                value={draft.choice}
                onChange={(event) => update({ choice: event.target.value as RepeatChoice })}
              >
                {choices.map((choice) => (
                  <option key={choice.value} value={choice.value}>
                    {choice.label}
                  </option>
                ))}
              </select>
            </div>
            {draft.choice === 'custom' ? (
              <>
                <div className="form-row">
                  <div className="segmented" role="radiogroup" aria-label={copy.form.customMode}>
                    {(['days', 'interval'] as const).map((mode) => (
                      <button
                        key={mode}
                        type="button"
                        role="radio"
                        aria-checked={draft.customMode === mode}
                        className={`segmented__item${draft.customMode === mode ? ' is-checked' : ''}`}
                        onClick={() => update({ customMode: mode })}
                      >
                        {mode === 'days' ? copy.form.customDays : copy.form.customInterval}
                      </button>
                    ))}
                  </div>
                </div>
                {draft.customMode === 'days' ? (
                  <div className="form-row weekday-chips" role="group" aria-label={copy.form.customDays}>
                    {[0, 1, 2, 3, 4, 5, 6].map((day) => {
                      const on = draft.customDays.includes(day) || (draft.customDays.length === 0 && day === weekdayFromMonday(draft.start));
                      return (
                        <button
                          key={day}
                          type="button"
                          className={`weekday-chip${on ? ' is-on' : ''}`}
                          aria-pressed={on}
                          aria-label={weekdayName(day)}
                          onClick={() => {
                            const current = draft.customDays.length === 0 ? [weekdayFromMonday(draft.start)] : draft.customDays;
                            const next = current.includes(day) ? current.filter((d) => d !== day) : [...current, day];
                            update({ customDays: next.sort((a, b) => a - b) });
                          }}
                        >
                          {weekdayLetter(day)}
                        </button>
                      );
                    })}
                  </div>
                ) : (
                  <div className="form-row">
                    <label htmlFor={ids.interval}>{copy.form.everyDays(draft.interval)}</label>
                    <input
                      id={ids.interval}
                      type="number"
                      className="field__input form-input--number"
                      min={2}
                      max={365}
                      value={draft.interval}
                      onChange={(event) => update({ interval: Math.min(Math.max(Number(event.target.value) || 2, 2), 365) })}
                    />
                  </div>
                )}
              </>
            ) : null}
            {repeating ? (
              <>
                {draft.times.map((time, index) => (
                  <div key={index} className="form-row">
                    <label htmlFor={`${ids.time}-${index}`}>{copy.form.timeItem(index + 1)}</label>
                    <span className="form-row__end">
                      <input
                        id={`${ids.time}-${index}`}
                        type="time"
                        className="field__input"
                        value={time}
                        onChange={(event) => update({ times: draft.times.map((t, i) => (i === index ? event.target.value : t)) })}
                      />
                      <button
                        type="button"
                        className="button button--icon form-remove"
                        aria-label={copy.form.removeTime}
                        onClick={() => update({ times: draft.times.filter((_, i) => i !== index) })}
                      >
                        <Icon name="close" size={14} />
                      </button>
                    </span>
                  </div>
                ))}
                <div className="form-row">
                  <button
                    type="button"
                    className="button button--plain"
                    onClick={() => {
                      const last = draft.times[draft.times.length - 1] ?? (draft.hasTime ? draft.time : '08:00');
                      const hour = Math.min(Number(last.slice(0, 2)) + (draft.times.length === 0 ? 0 : 4), 23);
                      const next = `${String(hour).padStart(2, '0')}:${last.slice(3, 5) || '00'}`;
                      update({ times: [...draft.times, draft.times.includes(next) ? '23:59' : next] });
                    }}
                  >
                    <Icon name="plus" size={14} />
                    {copy.form.addTime}
                  </button>
                </div>
              </>
            ) : null}
            <Problem text={problems.times} />
          </FormSection>

          <FormSection title={copy.form.filing} footer={draft.folder || draft.machine ? copy.detail.computerCaption : undefined}>
            <div className="form-row">
              <span id={`${ids.group}-space`}>{copy.form.space}</span>
              <div className="segmented" role="radiogroup" aria-labelledby={`${ids.group}-space`}>
                {(['pro', 'perso'] as const).map((value) => (
                  <button
                    key={value}
                    type="button"
                    role="radio"
                    aria-checked={draft.space === value}
                    className={`segmented__item${draft.space === value ? ' is-checked' : ''}`}
                    onClick={() => update({ space: value })}
                  >
                    {value === 'pro' ? commonCopy.space.pro : commonCopy.space.perso}
                  </button>
                ))}
              </div>
            </div>
            <div className="form-row">
              <label htmlFor={ids.group}>
                <Icon name="tag" size={14} />
                {copy.form.group}
              </label>
              <input
                id={ids.group}
                className="field__input form-input--end"
                placeholder={copy.form.groupPlaceholder}
                value={draft.group}
                maxLength={GROUP_LIMIT}
                onChange={(event) => update({ group: event.target.value })}
              />
            </div>
            <Problem text={problems.group} />
            {suggestions.length > 0 ? (
              <div className="form-row form-chips">
                {suggestions.map((group) => (
                  <button key={group} type="button" className="chip chip--button" aria-label={copy.form.groupUse(group)} onClick={() => update({ group })}>
                    <Icon name="tag" size={11} />
                    {group}
                  </button>
                ))}
              </div>
            ) : null}
            {draft.folder || draft.machine ? (
              <div className="form-row form-chips">
                {draft.folder ? (
                  <span className="chip">
                    <Icon name="folder" size={11} />
                    <span className="t-mono">{draft.folder}</span>
                  </span>
                ) : null}
                {draft.machine ? (
                  <span className="chip">
                    <Icon name="laptop" size={11} />
                    <span className="t-mono">{draft.machine}</span>
                  </span>
                ) : null}
              </div>
            ) : null}
          </FormSection>

          <FormSection
            title={copy.form.details}
            footer={draft.details.length >= DETAILS_LIMIT * 0.9 ? copy.form.counter(number(draft.details.length), number(DETAILS_LIMIT)) : undefined}
          >
            <label className="visually-hidden" htmlFor={ids.details}>
              {copy.form.details}
            </label>
            <textarea
              id={ids.details}
              className="form-input form-textarea"
              rows={4}
              placeholder={copy.form.detailsPlaceholder}
              maxLength={DETAILS_LIMIT}
              value={draft.details}
              onChange={(event) => update({ details: event.target.value })}
            />
            <Problem text={problems.details} />
          </FormSection>
        </form>
      </Dialog>
      {asksDiscard ? (
        <ConfirmDialog
          title={copy.form.discardTitle}
          confirm={copy.form.discardConfirm}
          cancel={copy.form.discardKeep}
          onCancel={() => setAsksDiscard(false)}
          onConfirm={onClose}
        />
      ) : null}
    </>
  );
}

function FormSection({ title, footer, children }: { title: string; footer?: string; children: ReactNode }) {
  return (
    <section className="form-section" aria-label={title}>
      <h3 className="t-section-header form-section-title">{title}</h3>
      <div className="form-card">{children}</div>
      {footer ? <p className="t-subheadline form-footnote">{footer}</p> : null}
    </section>
  );
}

