/**
 * The actions a session offers once the hub lists `sessions_manage`: rename, pin, archive,
 * delete, and a dialog for its note and its "done means" line (docs/hub-api.md §8.3).
 */

import { useEffect, useId, useState, type FormEvent } from 'react';
import type { SessionSummary } from '../../api/overview';
import { getSession } from '../../api/sessions';
import { hub } from '../../api/hub';
import { ConfirmDialog, Dialog } from '../../design/Dialog';
import { Menu } from '../../design/Menu';
import { displayTitle } from './model';
import { useSessionManage } from './manage';
import { manageCopy } from './manageCopy';

export function SessionMenu({ session }: { session: SessionSummary }) {
  const manage = useSessionManage(session.id);
  const [editing, setEditing] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const copy = manageCopy;
  return (
    <>
      <Menu
        label={copy.menu}
        items={[
          { label: copy.rename, icon: 'pencil', onSelect: () => setEditing(true) },
          { label: copy.note, icon: 'report', onSelect: () => setEditing(true) },
          { label: session.pinned ? copy.unpin : copy.pin, icon: 'pin', onSelect: () => void manage.pin(!session.pinned) },
          {
            label: session.archived ? copy.restore : copy.archive,
            icon: session.archived ? 'restore' : 'report',
            onSelect: () => void manage.archive(!session.archived),
          },
          'divider',
          { label: copy.delete, icon: 'trash', destructive: true, onSelect: () => setDeleting(true) },
        ]}
      />
      {editing ? <DetailsDialog session={session} onClose={() => setEditing(false)} /> : null}
      {deleting ? (
        <ConfirmDialog
          title={copy.deleteTitle}
          message={copy.deleteMessage}
          confirm={copy.deleteConfirm}
          cancel={copy.cancel}
          onCancel={() => setDeleting(false)}
          onConfirm={() => {
            setDeleting(false);
            void manage.remove();
          }}
        />
      ) : null}
    </>
  );
}

function DetailsDialog({ session, onClose }: { session: SessionSummary; onClose: () => void }) {
  const copy = manageCopy;
  const manage = useSessionManage(session.id);
  const [title, setTitle] = useState(displayTitle(session) ?? '');
  const [done, setDone] = useState(session.done_means ?? '');
  const [note, setNote] = useState('');
  const titleId = useId();
  const doneId = useId();
  const noteId = useId();

  useEffect(() => {
    if (!session.has_note) return;
    let live = true;
    void getSession(hub, session.id).then((detail) => {
      if (live) setNote(detail.note ?? '');
    });
    return () => {
      live = false;
    };
  }, [session.id, session.has_note]);

  const submit = (event: FormEvent) => {
    event.preventDefault();
    const changes: { title?: string | null; note?: string | null; done_means?: string | null } = {
      note: note.trim() || null,
      done_means: done.trim() || null,
    };
    if (title.trim() && title.trim() !== (displayTitle(session) ?? '')) changes.title = title.trim();
    void manage.details(changes);
    onClose();
  };

  return (
    <Dialog
      title={copy.dialogTitle}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {copy.cancel}
          </button>
          <button type="submit" form={`${titleId}-form`} className="button button--primary">
            {copy.save}
          </button>
        </>
      }
    >
      <form id={`${titleId}-form`} onSubmit={submit}>
        <div className="field">
          <label className="field__label" htmlFor={titleId}>
            {copy.titleLabel}
          </label>
          <input id={titleId} className="field__input" value={title} placeholder={copy.titleHint} maxLength={120} onChange={(event) => setTitle(event.target.value)} data-autofocus />
          <p className="field__help">{copy.titleHelp}</p>
        </div>
        <div className="field">
          <label className="field__label" htmlFor={doneId}>
            {copy.doneLabel}
          </label>
          <input id={doneId} className="field__input" value={done} placeholder={copy.doneHint} maxLength={300} onChange={(event) => setDone(event.target.value)} />
          <p className="field__help">{copy.doneHelp}</p>
        </div>
        <div className="field">
          <label className="field__label" htmlFor={noteId}>
            {copy.noteLabel}
          </label>
          <textarea id={noteId} className="field__input" rows={8} value={note} maxLength={20000} onChange={(event) => setNote(event.target.value)} />
          <p className="field__help">{copy.noteHelp}</p>
        </div>
      </form>
    </Dialog>
  );
}
