/**
 * The confirmation a key opens before a prompt is allowed. It shows what would be allowed, puts
 * the focus on Cancel (so Enter twice never allows), and takes no answer for a moment after it
 * opens, so a press meant for something else lands on nothing.
 */

import { useRef } from 'react';
import { Dialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';

export const CONFIRM_SETTLE_MS = 500;

export function AllowConfirm({
  title,
  riskNote,
  summary,
  detail,
  labels,
  working,
  onCancel,
  onAllow,
}: {
  title: string;
  /** The same risk line as the card, when the prompt is risky. */
  riskNote: string | null;
  summary: string | null | undefined;
  detail: string | null | undefined;
  labels: { cancel: string; allow: string };
  working: boolean;
  onCancel: () => void;
  onAllow: () => void;
}) {
  const openedAt = useRef(Date.now());
  const settled = () => Date.now() - openedAt.current >= CONFIRM_SETTLE_MS;
  return (
    <Dialog
      title={title}
      onClose={onCancel}
      footer={
        <>
          <button type="button" className="button" data-autofocus onClick={onCancel}>
            {labels.cancel}
          </button>
          <button
            type="button"
            className="button"
            disabled={working}
            onClick={() => {
              if (settled()) onAllow();
            }}
          >
            {labels.allow}
          </button>
        </>
      }
    >
      {riskNote ? (
        <p className="remote-prompt__risk t-subheadline" role="note">
          <Icon name="warning" size={12} />
          <span data-hub-content>{riskNote}</span>
        </p>
      ) : null}
      {summary ? <p data-hub-content>{summary}</p> : null}
      {detail ? (
        <pre className="remote-prompt__detail t-mono" data-hub-content>
          {detail}
        </pre>
      ) : null}
    </Dialog>
  );
}
