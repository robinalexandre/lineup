/**
 * Taking a session over from the terminal it is open in (docs/hub-api.md §8.17): Claude Code closes
 * there, at the end of its turn or at once, then the message runs from Lineup. The user says yes to
 * it first: once per device for the end of the turn, each time for "now", which cuts work.
 */

import { Dialog } from '../../../design/Dialog';
import { localValue } from '../../../shared/localValue';
import { remoteCopy } from './copy';

export const takeOverAgreed = localValue<boolean>('lineup.sessions.takeOver', false, (raw) => (typeof raw === 'boolean' ? raw : null));

export function TakeOverDialog({
  machine,
  now,
  onCancel,
  onConfirm,
}: {
  machine: string;
  /** At once, cutting the turn; else at its end. */
  now: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  const copy = remoteCopy.takeOver;
  return (
    <Dialog
      title={now ? copy.nowTitle : copy.endTitle}
      onClose={onCancel}
      footer={
        <>
          <button type="button" className="button" data-autofocus onClick={onCancel}>
            {remoteCopy.command.cancel}
          </button>
          <button type="button" className="button button--primary" onClick={onConfirm}>
            {now ? copy.nowAction : copy.endAction}
          </button>
        </>
      }
    >
      <p>{now ? copy.nowBody(machine) : copy.endBody(machine)}</p>
      <p className="t-footnote t-secondary">{copy.back}</p>
    </Dialog>
  );
}
