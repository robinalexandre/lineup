/**
 * What Portrait and Rêves share: the page with its one line saying what it is for, a failure
 * in words and the dialog that rewords a line. Every text shown here was written by the model
 * or the user: React renders it as text, never as markup.
 */

import { useId, useState, type ReactNode } from 'react';
import { Link, useLocation } from 'react-router';
import type { BackState } from '../chat/AssistantCard';
import { isHubError } from '../../api/errors';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { errorMessage } from '../../shared/copy';
import { commonCopy } from '../../shared/copy';
import { nightCopy } from './copy';
import '../../design/dialog.css';
import '../settings/settings.css';
import './night.css';

export function NightPage({
  title,
  intro,
  saidAbove = false,
  back,
  children,
}: {
  title: string;
  intro: string;
  /** The toolbar's line already says it on a wide screen. */
  saidAbove?: boolean;
  /** A screen one step under another: the way back to it. */
  back?: { to: string; label: string };
  children: ReactNode;
}) {
  const titleId = useId();
  const opened = (useLocation().state as Partial<BackState> | null)?.back;
  back ??= opened;
  return (
    <section className="settings assistant night" aria-labelledby={titleId}>
      {back ? (
        <Link className="button button--plain settings__back" to={back.to}>
          <Icon name="back" size={14} />
          {back.label}
        </Link>
      ) : null}
      <header className="night__head">
        <h1 className="t-large-title screen-title" id={titleId}>
          {title}
        </h1>
        <p className={`t-secondary${saidAbove ? ' night__intro--said' : ''}`}>{intro}</p>
      </header>
      {children}
    </section>
  );
}

/** A failed call in words; `off` for a feature the hub does not serve (`404`). */
export function nightErrorText(error: unknown, off: string): string {
  if (!isHubError(error)) return commonCopy.error.unknown;
  const raw = error.body?.code;
  if (raw === 'not_set_up') return nightCopy.memoryOff;
  if (error.code === 'answered') return nightCopy.answered;
  if (error.code === 'changed_elsewhere') return nightCopy.changedElsewhere;
  if (error.code === 'invalid') return nightCopy.refused;
  if (error.code === 'not_found') return off;
  return errorMessage(error);
}

/** One line reworded: 1 to `max` characters on one line. */
export function RewordDialog({
  title,
  initial,
  max,
  onClose,
  onSave,
}: {
  title: string;
  initial: string;
  max: number;
  onClose: () => void;
  onSave: (text: string) => Promise<boolean>;
}) {
  const [text, setText] = useState(initial);
  const [busy, setBusy] = useState(false);
  const id = useId();
  const words = text.replace(/\s+/g, ' ').trim();
  const save = async () => {
    setBusy(true);
    const done = await onSave(words);
    setBusy(false);
    if (done) onClose();
  };
  return (
    <Dialog
      title={title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {nightCopy.cancel}
          </button>
          <PendingButton
            className="button--primary"
            onClick={() => void save()}
            pending={busy}
            disabled={!busy && (words.length === 0 || words === initial)}
          >
            {nightCopy.save}
          </PendingButton>
        </>
      }
    >
      <div className="dialog-form">
        <label className="visually-hidden" htmlFor={id}>
          {title}
        </label>
        <textarea
          id={id}
          className="form-textarea"
          rows={3}
          maxLength={max}
          value={text}
          onChange={(event) => setText(event.target.value)}
          data-autofocus
        />
      </div>
    </Dialog>
  );
}
