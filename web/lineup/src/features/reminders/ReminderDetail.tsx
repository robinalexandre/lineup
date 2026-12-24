/**
 * A reminder (DESIGN §6.5): its state, when it comes back, its details and where it is filed,
 * with "Marquer comme fait" (or "Fait pour aujourd’hui") and "Reporter" up front and every
 * other action below.
 */

import type { ReactNode } from 'react';
import type { Reminder } from '../../api/reminders';
import { BottomBar, StatusGlyph, type ItemStatus } from '../../design/components';
import { Icon, type IconName } from '../../design/Icon';
import { commonCopy } from '../../shared/copy';
import { useNarrow } from '../../shared/hooks';
import { assistantCopy } from '../assistant/copy';
import { remindersCopy as copy } from './copy';
import {
  capitalised,
  parseLocalMoment,
  parseRepeat,
  reminderOffer,
  repeats,
  repeatText,
  type ReminderText,
} from './remindersModel';

const STATE_STATUS: Record<string, ItemStatus> = { due: 'attention', past: 'ready' };

export function ReminderDetail({
  reminder,
  text,
  readOnly,
  onComplete,
  onRestore,
  onSnooze,
  onEdit,
  onMove,
  onStop,
  onDelete,
  onSendToAssistant,
}: {
  reminder: Reminder;
  text: ReminderText;
  readOnly: boolean;
  onComplete: () => void;
  onRestore: () => void;
  onSnooze: () => void;
  onEdit: () => void;
  onMove: () => void;
  onStop: () => void;
  onDelete: () => void;
  onSendToAssistant: () => void;
}) {
  const offer = reminderOffer(reminder, text, readOnly);
  const on = parseLocalMoment(reminder.on);
  const repeat = parseRepeat(reminder.every);
  const until = parseLocalMoment(reminder.until)?.day;
  const next = parseLocalMoment(reminder.next);
  const closed = parseLocalMoment(reminder.closed);
  const context = text.context(reminder);
  const status = STATE_STATUS[reminder.state] ?? 'quiet';
  const stateWord = copy.detail.state[reminder.state as keyof typeof copy.detail.state] ?? copy.detail.state.later;
  const details = reminder.details && reminder.details !== reminder.title ? reminder.details : '';
  const narrow = useNarrow();
  const primary = (
    <>
      {offer.complete ? (
        <button type="button" className="button button--primary" onClick={onComplete} title={`${repeats(reminder) ? copy.action.doneToday : copy.action.done} (E)`}>
          <Icon name="check" size={15} />
          {repeats(reminder) ? copy.action.doneToday : copy.action.done}
        </button>
      ) : null}
      {offer.restore ? (
        <button type="button" className="button button--primary" onClick={onRestore} title={`${copy.action.restore} (E)`}>
          <Icon name="restore" size={15} />
          {copy.action.restore}
        </button>
      ) : null}
      {offer.snooze ? (
        <button type="button" className="button" onClick={onSnooze} title={`${copy.action.snooze} (S)`}>
          <Icon name="snooze" size={15} />
          {copy.action.snooze}
        </button>
      ) : null}
    </>
  );
  const hasPrimary = offer.complete || offer.restore || offer.snooze;

  return (
    <article className="reminder-detail" aria-labelledby="reminder-title">
      <header className="reminder-detail__header">
        <p className="reminder-detail__state">
          <span className="reminder-detail__bell">
            <Icon name="reminders" size={16} />
          </span>
          <span className={`chip reminder-state reminder-state--${status}`}>
            <StatusGlyph status={status} />
            {stateWord}
          </span>
        </p>
        <h2 className={`reminder-detail__title${reminder.state === 'past' ? ' t-secondary' : ''}`} id="reminder-title">
          {reminder.title}
        </h2>
        {context.length > 0 ? (
          <p className="t-subheadline">
            {context.map((part, index) => (
              <span key={index}>
                {index > 0 ? ' · ' : null}
                <span className={index === 0 && reminder.state === 'due' ? 'tone-text--attention' : undefined}>{part}</span>
              </span>
            ))}
          </p>
        ) : null}
        {hasPrimary && !narrow ? <div className="reminder-detail__primary">{primary}</div> : null}
      </header>
      {hasPrimary && narrow ? <BottomBar label={copy.detail.actions}>{primary}</BottomBar> : null}

      {!reminder.editable ? (
        <p className="reminder-detail__note t-subheadline">
          <Icon name="lock" size={13} />
          {copy.detail.readOnly}
        </p>
      ) : null}

      <Facts title={copy.detail.when}>
        {on ? <Fact icon="calendar" label={copy.detail.start} value={text.longDay(on.day)} /> : null}
        {on?.time ? <Fact icon="snooze" label={copy.detail.time} value={text.time(on.time)} /> : null}
        <Fact icon="repeat" label={copy.detail.repeat} value={capitalised(repeatText(repeat) ?? copy.form.never)} />
        {repeat.kind !== 'never' && reminder.times && reminder.times.length > 0 ? (
          <Fact icon="snooze" label={copy.detail.times} value={text.times(reminder.times)} />
        ) : null}
        {until ? <Fact icon="calendar" label={copy.detail.until} value={text.dayAndMonth(until)} /> : null}
        {next && reminder.state !== 'past' ? (
          <Fact icon="chevronRight" label={copy.detail.next} value={text.moment(next)} emphasised />
        ) : null}
        {reminder.done ? <Fact icon="check" label={copy.detail.lastDone} value={text.day(reminder.done)} /> : null}
        {closed ? <Fact icon="seal" label={copy.detail.closed} value={text.moment(closed)} /> : null}
      </Facts>

      {details ? (
        <Facts title={copy.detail.details}>
          <li className="reminder-detail__details">{details}</li>
        </Facts>
      ) : null}

      <Facts
        title={copy.detail.filing}
        footer={reminder.where || reminder.machine ? copy.detail.computerCaption : undefined}
      >
        <li className="fact">
          <span className="fact__label">
            <Icon name="sidebar" size={14} />
            {copy.detail.space}
          </span>
          <span className="fact__value reminder-detail__space">
            {reminder.space === 'pro' ? commonCopy.space.pro : commonCopy.space.perso}
          </span>
        </li>
        {reminder.group ? <Fact icon="tag" label={copy.detail.group} value={reminder.group} /> : null}
        {reminder.where ? <Fact icon="folder" label={copy.detail.folder} value={reminder.where} mono /> : null}
        {reminder.machine ? <Fact icon="laptop" label={copy.detail.machine} value={reminder.machine} mono /> : null}
      </Facts>

      {offer.edit || offer.move || offer.sendToAssistant ? (
        <div className="reminder-detail__actions">
          {offer.edit ? (
            <button type="button" className="button" onClick={onEdit}>
              <Icon name="pencil" size={14} />
              {copy.action.edit}
            </button>
          ) : null}
          {offer.sendToAssistant ? (
            <button type="button" className="button" onClick={onSendToAssistant}>
              <Icon name="paperplane" size={14} />
              {assistantCopy.action}
            </button>
          ) : null}
          {offer.move ? (
            <button type="button" className="button" onClick={onMove}>
              <Icon name="handoffs" size={14} />
              {reminder.space === 'pro' ? copy.action.moveToPerso : copy.action.moveToPro}
            </button>
          ) : null}
        </div>
      ) : null}
      {offer.stop || offer.delete ? (
        <div className="reminder-detail__actions">
          {offer.stop ? (
            <button type="button" className="button reminder-detail__destructive" onClick={onStop}>
              <Icon name="stop" size={14} />
              {copy.action.stopLong}
            </button>
          ) : null}
          {offer.delete ? (
            <button type="button" className="button reminder-detail__destructive" onClick={onDelete} title={`${copy.action.deleteLong} (${copy.action.deleteKey})`}>
              <Icon name="trash" size={14} />
              {copy.action.deleteLong}
            </button>
          ) : null}
        </div>
      ) : null}
    </article>
  );
}

function Facts({ title, children, footer }: { title: string; children: ReactNode; footer?: string }) {
  return (
    <section className="facts" aria-label={title}>
      <h3 className="facts__title t-section-header">{title}</h3>
      <ul className="facts__card">{children}</ul>
      {footer ? <p className="facts__footer t-subheadline">{footer}</p> : null}
    </section>
  );
}

function Fact({
  icon,
  label,
  value,
  mono = false,
  emphasised = false,
}: {
  icon: IconName;
  label: string;
  value: string;
  mono?: boolean;
  emphasised?: boolean;
}) {
  return (
    <li className="fact">
      <span className="fact__label">
        <Icon name={icon} size={14} />
        {label}
      </span>
      <span className={`fact__value${mono ? ' t-mono' : ''}${emphasised ? ' fact__value--emphasised' : ''}`}>{value}</span>
    </li>
  );
}
