/**
 * "Modifier" on a plain note (DESIGN §6.6): the title and the body as markdown source,
 * 20 000 characters at most, a counter from 90 %, a monospaced toggle. A `412` keeps the
 * draft and shows the version saved elsewhere beside it; a `409` (the note runs by itself
 * now) closes the editor.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent, type KeyboardEvent } from 'react';
import { isHubError } from '../../api/errors';
import { getHandoff, updateHandoff, type Handoff } from '../../api/handoffs';
import { hub } from '../../api/hub';
import { Banner } from '../../design/components';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { errorMessage } from '../../shared/copy';
import { modLabel } from '../../shell/sessionKeys';
import { number } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { handoffsCopy as copy } from './copy';
import { Markdown } from './Markdown';
import { putHandoff, writeFailure } from './useHandoffs';

export const BODY_LIMIT = 20_000;
export const TITLE_LIMIT = 200;
const MONO_KEY = 'lineup.handoffs.monospaced';

function readMono(): boolean {
  try {
    return window.localStorage.getItem(MONO_KEY) !== 'no';
  } catch {
    return true;
  }
}

export function HandoffEditor({ handoff, onClose }: { handoff: Handoff; onClose: () => void }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [base, setBase] = useState(handoff);
  const [title, setTitle] = useState(handoff.title);
  const [body, setBody] = useState(handoff.body);
  const [mono, setMono] = useState(readMono);
  const [saving, setSaving] = useState(false);
  const [conflict, setConflict] = useState<Handoff | null>(null);
  const [problem, setProblem] = useState<{ field: string | null; text: string } | null>(null);
  const [asksDiscard, setAsksDiscard] = useState(false);
  const titleId = useId();
  const bodyId = useId();
  const dirty = title !== handoff.title || body !== handoff.body;
  const titleMissing = !title.trim();

  const cancel = () => (dirty ? setAsksDiscard(true) : onClose());

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    if (titleMissing || saving) return;
    setSaving(true);
    setProblem(null);
    try {
      const { handoff: next } = await updateHandoff(hub, base.id, { title: title.trim(), body }, base.rev);
      putHandoff(queryClient, base.id, next);
      toast.show({ text: copy.toast.saved });
      onClose();
    } catch (error) {
      if (!isHubError(error)) throw error;
      if (error.code === 'changed_elsewhere') {
        const current = error.current<Handoff>() ?? (await getHandoff(hub, base.id).catch(() => null))?.handoff ?? null;
        setProblem({ field: null, text: errorMessage(error) });
        if (current) {
          // The draft stays; it saves on top of the latest `rev`, the latest body shown beside it.
          setConflict(current);
          setBase(current);
          putHandoff(queryClient, current.id, current);
        }
      } else if (error.code === 'invalid') {
        setProblem({ field: error.field ?? null, text: error.detail });
      } else {
        toast.show({ text: writeFailure(error, 0) });
        if (error.code === 'runs_by_itself') onClose();
      }
    } finally {
      setSaving(false);
    }
  };

  const onKey = (event: KeyboardEvent<HTMLFormElement>) => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
      event.preventDefault();
      void save();
    } else if (event.key === 'Escape') {
      event.preventDefault();
      cancel();
    }
  };

  const toggleMono = () => {
    setMono((value) => {
      try {
        window.localStorage.setItem(MONO_KEY, value ? 'no' : 'yes');
      } catch {
        // Not remembered: the choice still holds while the editor is open.
      }
      return !value;
    });
  };

  return (
    <form className="handoff-editor" onSubmit={save} onKeyDown={onKey} aria-label={copy.form.editTitle}>
      <div className="handoff-detail__toolbar">
        <h2 className="t-headline handoff-editor__heading">{copy.form.editTitle}</h2>
        <button type="button" className="button" onClick={cancel}>
          {copy.form.cancel}
        </button>
        <PendingButton type="submit" className="button--primary" pending={saving} disabled={titleMissing && !saving} title={`${copy.form.save} (${modLabel('KeyS')})`}>
          <Icon name="check" size={14} />
          {copy.form.save}
        </PendingButton>
      </div>
      {problem && problem.field === null ? (
        <Banner tone={conflict ? 'amber' : 'red'} icon="warning">
          {problem.text}
        </Banner>
      ) : null}
      {conflict ? (
        <details className="handoff-editor__current" open>
          <summary className="t-headline">{copy.form.currentVersion}</summary>
          <Markdown source={conflict.body} links={false} />
        </details>
      ) : null}
      <div className="form-section">
        <label className="t-section-header form-section-title" htmlFor={titleId}>
          {copy.form.title}
        </label>
        <input
          id={titleId}
          className="field__input handoff-editor__title"
          value={title}
          maxLength={TITLE_LIMIT}
          onChange={(event) => setTitle(event.target.value.replace(/[\r\n]/g, ''))}
          aria-invalid={titleMissing || problem?.field === 'title' ? true : undefined}
          autoFocus
        />
        {titleMissing ? <p className="field__error">{copy.form.errorTitle}</p> : null}
        {problem?.field === 'title' ? <p className="field__error">{problem.text}</p> : null}
      </div>
      <div className="form-section">
        <div className="handoff-editor__body-head">
          <label className="t-section-header form-section-title" htmlFor={bodyId}>
            {copy.form.body}
          </label>
          <button type="button" className={`chip chip--button${mono ? ' is-on' : ''}`} aria-pressed={mono} aria-label={copy.form.monospaced} onClick={toggleMono}>
            {copy.form.monospacedShort}
          </button>
        </div>
        <textarea
          id={bodyId}
          className={`field__input handoff-editor__body${mono ? ' t-mono' : ''}`}
          value={body}
          maxLength={BODY_LIMIT}
          onChange={(event) => setBody(event.target.value)}
          spellCheck={!mono}
        />
        <div className="handoff-editor__foot">
          {problem?.field === 'body' ? <p className="field__error">{problem.text}</p> : <span />}
          {body.length >= BODY_LIMIT * 0.9 ? (
            <span className={`form-counter${body.length >= BODY_LIMIT ? ' form-counter--full' : ''}`}>
              {copy.form.counter(number(body.length), number(BODY_LIMIT))}
            </span>
          ) : null}
        </div>
      </div>
      {asksDiscard ? (
        <ConfirmDialog
          title={copy.form.discardTitle}
          confirm={copy.form.discardConfirm}
          cancel={copy.form.discardKeep}
          onCancel={() => setAsksDiscard(false)}
          onConfirm={onClose}
        />
      ) : null}
    </form>
  );
}
