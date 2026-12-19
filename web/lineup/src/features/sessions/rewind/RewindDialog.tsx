/**
 * "Rewind to here" (docs/hub-api.md §8.25): the conversation continues from before the message,
 * which goes back into the message box. With "also put the files back", the list of what changes
 * is shown first; the confirmation carries its digest, and the computer checks it again and keeps
 * the files as they are now so the restore can be undone.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useId, useState } from 'react';
import { newIdempotencyKey } from '../../../api/client';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { previewRewind, rewindTo, undoRestore, type FileChange, type Rewound } from '../../../api/sessionRewind';
import { Dialog } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { useToast } from '../../../shared/toast';
import { trusted } from '../remote/queries';
import { rewindError } from './access';
import { rewindCopy } from './copy';
import { putDraft } from './draft';

function ChangeList({ changes, total }: { changes: FileChange[]; total: number }) {
  const copy = rewindCopy.files;
  return (
    <>
      <ul className="rewind__list t-mono" aria-label={copy.listLabel} data-hub-content>
        {changes.map((change) => (
          <li key={change.path}>
            <span className="t-secondary">{change.action === 'restore' ? copy.restore : copy.delete}</span> {change.path}
          </li>
        ))}
      </ul>
      {total > changes.length ? <p className="t-footnote t-secondary">{copy.more(total - changes.length)}</p> : null}
    </>
  );
}

export function RewindDialog({
  sessionId,
  messageUuid,
  messageText,
  onClose,
}: {
  sessionId: string;
  messageUuid: string;
  /** The message, which goes back into the message box. */
  messageText: string;
  onClose: () => void;
}) {
  const copy = rewindCopy;
  const toast = useToast();
  const checkId = useId();
  const preview = useQuery({
    queryKey: ['sessions', 'rewind', sessionId, messageUuid],
    queryFn: ({ signal }) => previewRewind(hub, sessionId, messageUuid, signal),
    retry: false,
    gcTime: 0,
    staleTime: 0,
  });
  const [withFiles, setWithFiles] = useState(false);
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [key, setKey] = useState(newIdempotencyKey);
  const [undoKey, setUndoKey] = useState(newIdempotencyKey);
  useEffect(() => setKey(newIdempotencyKey()), [withFiles]);
  const [done, setDone] = useState<Rewound | null>(null);
  const [undone, setUndone] = useState(false);

  const found = preview.data;
  const busy = found?.busy === 'running' ? copy.busyRunning : found?.busy === 'open_elsewhere' ? copy.busyTerminal : null;
  const listed = found?.files === 'ok' && found.digest !== null && found.total > 0;
  const filesNote = !found
    ? null
    : found.files === 'off'
      ? copy.files.off
      : found.files === 'none'
        ? copy.files.none
        : found.total === 0
          ? copy.files.nothing
          : null;
  const restoring = withFiles && listed;

  const submit = async () => {
    if (!found) return;
    setWorking(true);
    setProblem(null);
    try {
      const result = await trusted(() =>
        rewindTo(hub, sessionId, messageUuid, restoring && found.digest ? { digest: found.digest } : null, key),
      );
      putDraft(sessionId, messageText);
      toast.show({ text: copy.toast });
      if (result.undo) setDone(result);
      else onClose();
    } catch (error) {
      setProblem(rewindError(error));
      if (!(isHubError(error) && error.status === 0)) setKey(newIdempotencyKey());
    } finally {
      setWorking(false);
    }
  };

  const undo = async () => {
    const wanted = done?.undo;
    if (!wanted?.digest) return;
    setWorking(true);
    setProblem(null);
    try {
      await trusted(() => undoRestore(hub, sessionId, { n: wanted.n, digest: wanted.digest as string }, undoKey));
      setUndone(true);
    } catch (error) {
      setProblem(rewindError(error));
      if (!(isHubError(error) && error.status === 0)) setUndoKey(newIdempotencyKey());
    } finally {
      setWorking(false);
    }
  };

  if (done) {
    return (
      <Dialog
        title={copy.doneTitle}
        onClose={onClose}
        footer={
          <>
            {done.undo?.digest && !undone ? (
              <PendingButton
                className="button"
                pending={working}
                expecting="seconds"
                stage={copy.undoing}
                stages={[copy.undoing]}
                onClick={() => void undo()}
              >
                {copy.undo}
              </PendingButton>
            ) : null}
            <button type="button" className="button button--primary" onClick={onClose} data-autofocus>
              {copy.close}
            </button>
          </>
        }
      >
        <p>{copy.done}</p>
        {done.restored > 0 ? <p>{copy.doneFiles(done.restored)}</p> : null}
        {undone ? (
          <p role="status">{copy.undone}</p>
        ) : done.undo ? (
          <>
            <p className="t-footnote t-secondary">{copy.undoList}</p>
            <ChangeList changes={done.undo.changes} total={done.undo.total} />
          </>
        ) : null}
        {problem ? (
          <p className="field__error" role="alert">
            {problem}
          </p>
        ) : null}
      </Dialog>
    );
  }

  return (
    <Dialog
      title={copy.rewindTitle}
      onClose={onClose}
      role="alertdialog"
      footer={
        <>
          <button type="button" className="button" onClick={onClose} disabled={working} data-autofocus>
            {copy.cancel}
          </button>
          <PendingButton
            className="button--primary"
            pending={working}
            disabled={!found || busy !== null}
            expecting="seconds"
            stage={copy.working}
            stages={[copy.working]}
            onClick={() => void submit()}
          >
            {restoring ? copy.submitFiles : copy.submit}
          </PendingButton>
        </>
      }
    >
      <div className="rewind">
        <p>{copy.explain}</p>
        {preview.isPending ? <p className="t-secondary">{copy.reading}</p> : null}
        {preview.isError ? (
          <p className="field__error" role="alert">
            {rewindError(preview.error)}
          </p>
        ) : null}
        {busy ? (
          <p className="field__error" role="alert">
            {busy}
          </p>
        ) : null}
        {found && !busy ? (
          <>
            {listed ? (
              <div className="field">
                <label className="rewind__check" htmlFor={checkId}>
                  <input id={checkId} type="checkbox" checked={withFiles} onChange={(event) => setWithFiles(event.target.checked)} />
                  {copy.files.label}
                </label>
              </div>
            ) : filesNote ? (
              <p className="t-footnote t-secondary">{filesNote}</p>
            ) : null}
            {restoring ? (
              <>
                <p className="t-footnote">{copy.files.count(found.total)}</p>
                <ChangeList changes={found.changes} total={found.total} />
                <p className="t-footnote t-secondary">{copy.files.keeps}</p>
              </>
            ) : null}
          </>
        ) : null}
        {problem ? (
          <p className="field__error" role="alert">
            {problem}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}
