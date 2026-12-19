/**
 * "Fork from here" (docs/hub-api.md §8.25): a new session that continues this one up to just
 * before the message, in the same folder or in a new worktree, with the message as its first one
 * (changed if wanted). This session does not change.
 */

import { useEffect, useId, useState } from 'react';
import { useNavigate } from 'react-router';
import { newIdempotencyKey } from '../../../api/client';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { forkFrom } from '../../../api/sessionRewind';
import { paths } from '../../../app/links';
import { Dialog } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { useToast } from '../../../shared/toast';
import { trusted } from '../remote/queries';
import { rewindError } from './access';
import { rewindCopy } from './copy';

const BRANCH = /^(?!.*\.\.)(?!.*\/\/)[A-Za-z0-9][A-Za-z0-9._/-]{0,199}$/;

export function ForkDialog({
  sessionId,
  messageUuid,
  messageText,
  onClose,
}: {
  sessionId: string;
  messageUuid: string;
  messageText: string;
  onClose: () => void;
}) {
  const copy = rewindCopy;
  const ids = { where: useId(), branch: useId(), text: useId() };
  const navigate = useNavigate();
  const toast = useToast();
  const [where, setWhere] = useState<'same' | 'worktree'>('same');
  const [branch, setBranch] = useState('');
  const [text, setText] = useState(messageText);
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [key, setKey] = useState(newIdempotencyKey);
  useEffect(() => setKey(newIdempotencyKey()), [where, branch, text]);
  const branchOk = where === 'same' || (BRANCH.test(branch) && !branch.endsWith('/') && !branch.endsWith('.lock'));

  const submit = async () => {
    setWorking(true);
    setProblem(null);
    try {
      const forked = await trusted(() =>
        forkFrom(
          hub,
          sessionId,
          {
            messageUuid,
            where,
            ...(where === 'worktree' ? { branch } : {}),
            text,
          },
          key,
        ),
      );
      toast.show({ text: copy.forked });
      onClose();
      if (forked.sessionId) navigate(paths.session(forked.sessionId));
    } catch (error) {
      setProblem(rewindError(error));
      // A lost answer keeps its key: trying again must not fork twice.
      if (!(isHubError(error) && error.status === 0)) setKey(newIdempotencyKey());
    } finally {
      setWorking(false);
    }
  };

  return (
    <Dialog
      title={copy.forkTitle}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose} disabled={working}>
            {copy.cancel}
          </button>
          <PendingButton
            className="button--primary"
            pending={working}
            disabled={!branchOk || !text.trim()}
            expecting="seconds"
            stage={copy.forking}
            stages={[copy.forking]}
            onClick={() => void submit()}
          >
            {copy.forkSubmit}
          </PendingButton>
        </>
      }
    >
      <div className="dialog__fields">
        <p>{copy.forkExplain}</p>
        <fieldset className="field">
          <legend className="field__label">{copy.where}</legend>
          <label className="rewind__check">
            <input type="radio" name={ids.where} checked={where === 'same'} onChange={() => setWhere('same')} />
            {copy.whereSame}
          </label>
          <label className="rewind__check">
            <input type="radio" name={ids.where} checked={where === 'worktree'} onChange={() => setWhere('worktree')} />
            {copy.whereWorktree}
          </label>
        </fieldset>
        {where === 'worktree' ? (
          <div className="field">
            <label className="field__label" htmlFor={ids.branch}>
              {copy.branchLabel}
            </label>
            <input
              id={ids.branch}
              className="field__input t-mono"
              value={branch}
              autoComplete="off"
              spellCheck={false}
              onChange={(event) => setBranch(event.target.value)}
            />
            <span className="field__help">{branch && !branchOk ? copy.branchBad : copy.branchHelp}</span>
          </div>
        ) : null}
        <div className="field">
          <label className="field__label" htmlFor={ids.text}>
            {copy.messageLabel}
          </label>
          <textarea id={ids.text} className="field__input" rows={4} value={text} onChange={(event) => setText(event.target.value)} />
        </div>
        {problem ? (
          <p className="field__error" role="alert">
            {problem}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}
