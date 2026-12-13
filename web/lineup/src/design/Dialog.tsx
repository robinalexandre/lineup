/**
 * A sheet over the window (the native app's sheets and alerts, DESIGN §3.2): centred, focus
 * trapped inside and given back on close, Escape and a click outside close it unless the
 * caller says no (a dirty form asks first). Styles in `dialog.css`.
 */

import { useEffect, useId, useRef, type KeyboardEvent, type ReactNode } from 'react';
import { Icon } from './Icon';
import './dialog.css';

const FOCUSABLE = 'input:not([disabled]), textarea:not([disabled]), select:not([disabled]), button:not([disabled]), a[href]';

export function Dialog({
  title,
  onClose,
  children,
  footer,
  size = 'form',
  role = 'dialog',
  describedBy,
}: {
  title: string;
  /** Called for Escape and a click outside. */
  onClose: () => void;
  children: ReactNode;
  footer?: ReactNode;
  size?: 'form' | 'wide' | 'alert';
  role?: 'dialog' | 'alertdialog';
  describedBy?: string;
}) {
  const panel = useRef<HTMLDivElement>(null);
  const titleId = useId();

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    const first =
      panel.current?.querySelector<HTMLElement>('[data-autofocus]') ?? panel.current?.querySelector<HTMLElement>(FOCUSABLE);
    first?.focus();
    return () => previous?.focus?.();
  }, []);

  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    event.stopPropagation();
    if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    } else if (event.key === 'Tab') {
      const focusable = Array.from(panel.current?.querySelectorAll<HTMLElement>(FOCUSABLE) ?? []);
      if (focusable.length === 0) return;
      const first = focusable[0]!;
      const last = focusable[focusable.length - 1]!;
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    }
  };

  return (
    <div className="dialog-backdrop" onMouseDown={onClose}>
      <div
        ref={panel}
        className={`dialog dialog--${size}`}
        role={role}
        aria-modal="true"
        aria-labelledby={titleId}
        aria-describedby={describedBy}
        onKeyDown={onKey}
        onMouseDown={(event) => event.stopPropagation()}
      >
        <h2 className="dialog__title t-headline" id={titleId}>
          {title}
        </h2>
        <div className="dialog__body">{children}</div>
        {footer ? <div className="dialog__footer">{footer}</div> : null}
      </div>
    </div>
  );
}

/** The line under a form field that names what is wrong (DESIGN §10: a 422 under its field). */
export function FieldProblem({ text }: { text: string | undefined | null }) {
  if (!text) return null;
  return (
    <p className="field__error form-problem" role="alert">
      <Icon name="attention" size={13} />
      {text}
    </p>
  );
}

/** A question before a write that cannot be undone ("Arrêter ce rappel pour de bon ?"). */
export function ConfirmDialog({
  title,
  message,
  confirm,
  cancel,
  destructive = true,
  onConfirm,
  onCancel,
}: {
  title: string;
  message?: string;
  confirm: string;
  cancel: string;
  destructive?: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}) {
  const messageId = useId();
  return (
    <Dialog
      title={title}
      onClose={onCancel}
      size="alert"
      role="alertdialog"
      describedBy={message ? messageId : undefined}
      footer={
        <>
          <button type="button" className="button" onClick={onCancel} data-autofocus>
            {cancel}
          </button>
          <button type="button" className={`button ${destructive ? 'button--destructive' : 'button--primary'}`} onClick={onConfirm}>
            {confirm}
          </button>
        </>
      }
    >
      {message ? (
        <p id={messageId} className="t-secondary">
          {message}
        </p>
      ) : null}
    </Dialog>
  );
}
