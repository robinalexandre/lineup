/**
 * The confirmation every `!` command passes before it is sent (docs/hub-api.md §8.4, "Shell
 * commands"): the exact command, whole, the computer, the session's folder and the time limit.
 * Cancel takes the focus, so Return never runs it; only a click on Run does.
 */

import { useId } from 'react';
import { Dialog } from '../../../design/Dialog';
import { commonCopy } from '../../../shared/copy';
import { remoteCopy } from './copy';

export function ShellConfirmDialog({
  command,
  machine,
  folder,
  branch,
  limit,
  onRun,
  onCancel,
}: {
  command: string;
  machine: string;
  folder: string | null;
  branch: string | null;
  limit: string;
  onRun: () => void;
  onCancel: () => void;
}) {
  const copy = remoteCopy.shell;
  const whereId = useId();
  const commandId = useId();
  const place = [folder, branch].filter(Boolean).join(' · ');
  return (
    <Dialog
      title={copy.confirmTitle(machine)}
      onClose={onCancel}
      role="alertdialog"
      describedBy={whereId}
      footer={
        <>
          <button type="button" className="button" onClick={onCancel} data-autofocus>
            {commonCopy.cancel}
          </button>
          <button type="button" className="button button--primary" onClick={onRun}>
            {copy.confirm}
          </button>
        </>
      }
    >
      <div className="shell-confirm">
        <span className="field__label" id={commandId}>
          {copy.command}
        </span>
        <pre className="shell-confirm__command t-mono" aria-labelledby={commandId} tabIndex={0} data-hub-content>
          {command}
        </pre>
        <dl className="shell-confirm__facts">
          <div>
            <dt>{copy.computer}</dt>
            <dd>{machine}</dd>
          </div>
          <div>
            <dt>{copy.folder}</dt>
            <dd className="t-mono" data-hub-content>
              {place || '—'}
            </dd>
          </div>
          <div>
            <dt>{copy.limit}</dt>
            <dd>{limit}</dd>
          </div>
        </dl>
        <p id={whereId} className="t-footnote t-secondary">
          {copy.where}
        </p>
      </div>
    </Dialog>
  );
}
