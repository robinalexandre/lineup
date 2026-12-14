/**
 * A session's changes (docs/hub-api.md §8.12): what it has not committed yet and what it
 * committed since its base, read on its computer by its runner, each file's hunks drawn like a
 * pull request's. Opening the view asks the runner to read the folder once; « Actualiser » asks
 * again. Lines take notes as a PR's files do, kept on the hub per session, and « Envoyer les
 * notes… » sends the unresolved ones to the session as one message, only on the user's tap.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import { Link } from 'react-router';
import { newIdempotencyKey } from '../../../api/client';
import type { DiffHunk } from '../../../api/dev';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import type { SessionSummary } from '../../../api/overview';
import {
  addChangeNote,
  changesKey,
  deleteChangeNote,
  draftChangeNotes,
  markChangeNotesSent,
  refreshSessionChanges,
  sessionChangesQuery,
  updateChangeNote,
  type ChangeFile,
  type ChangeList,
  type ChangeListName,
  type ChangeNote,
  type Changes,
  type NewChangeNote,
  type SessionChanges,
} from '../../../api/sessionChanges';
import { serverCode, type SessionDraft } from '../../../api/sessionFeedback';
import { paths } from '../../../app/links';
import { EmptyState, SkeletonRow } from '../../../design/components';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy, errorMessage } from '../../../shared/copy';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { useToast } from '../../../shared/toast';
import { DetailSection } from '../../dev/components';
import { devCopy } from '../../dev/copy';
import '../../dev/dev.css';
import {
  FileCounts,
  FileDiff,
  NoteCard,
  NoteComposer,
  pendingNote,
  placeNotes,
  selectLine,
  useNoteWrites,
  type Composing,
  type NoteActions,
  type NumberedLine,
  type Selection,
  type ShownNote,
} from '../../dev/PullRequestFiles';
import { DraftSheet } from '../../dev/SessionSheet';
import { sessionTitle } from '../model';
import { useSessionDetail } from '../queries';
import { remoteOffered } from '../remote/queries';
import { sessionsCopy } from '../copy';
import { changesCopy } from './copy';
import { matchFile } from './turnFiles';
import './changes.css';

const LISTS: readonly ChangeListName[] = ['uncommitted', 'committed'];
/** Past this many files, they open folded. */
const OPEN_FILES = 10;

type Shown = ShownNote<ChangeNote, NewChangeNote>;
type Draft = Omit<NewChangeNote, 'text'>;

const fileKey = (list: ChangeListName, path: string) => `${list}|${path}`;
const anchorOf = (list: ChangeListName, path: string) => `changes-${list}-${encodeURIComponent(path)}`;

export function ChangesView({ sessionId, file }: { sessionId: string; file: string | null }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const now = useNow(60_000);
  const key = changesKey(sessionId);
  const query = useQuery(sessionChangesQuery(hub, sessionId));
  const session = useSessionDetail(sessionId).data?.session;
  const data = query.data;
  const changes = data?.changes ?? null;

  const [refreshing, setRefreshing] = useState(false);
  const [refreshError, setRefreshError] = useState<string | null>(null);
  const [selection, setSelection] = useState<{ list: ChangeListName; at: Selection } | null>(null);
  const [composing, setComposing] = useState<Composing<Draft> | null>(null);
  const [hideResolved, setHideResolved] = useState(false);
  const [folded, setFolded] = useState<ReadonlyMap<string, boolean>>(new Map());
  const [sending, setSending] = useState(false);
  const hideId = useId();

  const refresh = useCallback(async () => {
    setRefreshing(true);
    setRefreshError(null);
    try {
      const answer = await refreshSessionChanges(hub, sessionId);
      queryClient.setQueryData<SessionChanges | null>(changesKey(sessionId), answer);
    } catch (error) {
      const code = serverCode(error);
      // The runner's state changed since the last read: read it again, the view says which.
      if (code === 'runner_too_old' || code === 'runner_offline') void queryClient.invalidateQueries({ queryKey: changesKey(sessionId) });
      else setRefreshError(isHubError(error) ? errorMessage(error) : commonCopy.error.unknown);
    } finally {
      setRefreshing(false);
    }
  }, [sessionId, queryClient]);

  // One read of the folder when the view opens and the runner can be asked.
  const asked = useRef(false);
  const runner = data?.runner;
  useEffect(() => {
    if (asked.current || runner !== 'ready') return;
    asked.current = true;
    void refresh();
  }, [runner, refresh]);

  const writes = useNoteWrites<ChangeNote, NewChangeNote>({
    key,
    add: (draft, idempotency) => addChangeNote(hub, sessionId, draft, idempotency),
    update: (id, patch) => updateChangeNote(hub, sessionId, id, patch),
    remove: (id) => deleteChangeNote(hub, sessionId, id),
    pending: (draft, id) => ({ ...pendingNote(id, { ...draft, head: draft.changes }), list: draft.list }),
  });

  const save = async (draft: NewChangeNote, idempotency?: string, retryOf?: string) => {
    const result = await writes.save(draft, idempotency, retryOf);
    if (!result.ok && serverCode(result.error) === 'changes_moved') {
      toast.show({ text: changesCopy.changesMoved });
      void query.refetch();
    }
  };

  const noteActions: NoteActions<Shown> = {
    resolve: (note) => writes.change(note, { resolved: !note.resolved }),
    edit: (note) => setComposing({ kind: 'edit', note }),
    remove: writes.remove,
    retry: (note) => {
      const failure = note.failure;
      if (!failure) return;
      if (serverCode(failure.error) === 'changes_moved' && changes) {
        void save({ ...failure.draft, changes: changes.id }, newIdempotencyKey(), note.id);
      } else {
        void save(failure.draft, failure.key, note.id);
      }
    },
    reload: () => void query.refetch(),
    movedText: changesCopy.movedOnCard,
    retryWhenMoved: true,
    writtenAt: () => null,
  };

  const allNotes: Shown[] = useMemo(() => [...(data?.notes ?? []), ...writes.failed], [data, writes.failed]);
  const shownNotes = hideResolved ? allNotes.filter((n) => !n.resolved) : allNotes;
  const placements = useMemo(() => {
    const result = new Map<ChangeListName, ReturnType<typeof placeNotes<Shown>>>();
    for (const list of LISTS) {
      const mine = shownNotes.filter((n) => n.list === list);
      result.set(list, changes ? placeNotes(mine, changes[list].files) : { byRow: new Map(), off: mine });
    }
    return result;
  }, [changes, shownNotes]);
  const off = LISTS.flatMap((list) => placements.get(list)?.off ?? []);
  const saved = data?.notes ?? [];
  const unresolved = saved.filter((n) => !n.resolved && !n.pending);
  const resolvedCount = saved.filter((n) => n.resolved).length;
  const sends = remoteOffered();

  // A link to one file (a turn's card): open it and bring it into view once it is listed.
  const target = useMemo(() => (changes && file ? findTarget(changes, file) : null), [changes, file]);
  const scrolled = useRef<string | null>(null);
  useEffect(() => {
    if (!target) return;
    const id = fileKey(target.list, target.path);
    if (scrolled.current === id) return;
    scrolled.current = id;
    setFolded((map) => new Map(map).set(id, false));
    window.setTimeout(() => document.getElementById(anchorOf(target.list, target.path))?.scrollIntoView?.({ block: 'start' }), 0);
  }, [target]);

  const totalFiles = changes ? changes.committed.files.length + changes.uncommitted.files.length : 0;
  const isOpen = (list: ChangeListName, path: string) => !(folded.get(fileKey(list, path)) ?? totalFiles > OPEN_FILES);
  const toggle = (list: ChangeListName, path: string) =>
    setFolded((map) => new Map(map).set(fileKey(list, path), isOpen(list, path)));

  const loadDraft = useCallback(
    async (): Promise<SessionDraft> => toSessionDraft(await draftChangeNotes(hub, sessionId), session ?? null),
    [sessionId, session],
  );

  let body;
  if (query.isPending) {
    body = (
      <ul className="list-section__rows" aria-busy="true" aria-label={changesCopy.loading}>
        {[0, 1, 2].map((seed) => (
          <SkeletonRow key={seed} seed={seed} />
        ))}
      </ul>
    );
  } else if (query.isError) {
    body = (
      <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
        {isHubError(query.error, 'offline') ? commonCopy.state.offlineEmpty : isHubError(query.error) ? errorMessage(query.error) : commonCopy.error.unknown}
      </EmptyState>
    );
  } else if (data === null || data === undefined) {
    body = <EmptyState>{changesCopy.notOnServer}</EmptyState>;
  } else if (!changes) {
    body = (
      <EmptyState
        action={data.runner === 'ready' && !refreshing ? { label: changesCopy.refresh, onClick: () => void refresh() } : undefined}
      >
        {data.runner === 'needs_update'
          ? changesCopy.needsUpdate
          : data.runner === 'offline' || data.runner === 'none'
            ? changesCopy.offlineEmpty
            : refreshing
              ? changesCopy.refreshing
              : changesCopy.empty}
      </EmptyState>
    );
  } else {
    body = (
      <>
        {data.notes.length > 0 || writes.failed.length > 0 ? (
          <div className="dev-notes-summary">
            <p className="dev-notes-summary__count">
              {unresolved.length > 0 ? devCopy.notes.toSend(unresolved.length) : devCopy.notes.allResolved}
              {resolvedCount > 0 && unresolved.length > 0 ? ` · ${devCopy.notes.resolvedCount(resolvedCount)}` : ''}
            </p>
            {resolvedCount > 0 ? (
              <label className="dev-notes-summary__toggle t-caption" htmlFor={hideId}>
                <input id={hideId} type="checkbox" checked={hideResolved} onChange={(e) => setHideResolved(e.target.checked)} />
                {devCopy.notes.hideResolved}
              </label>
            ) : null}
            {sends ? (
              <button type="button" className="button button--primary" onClick={() => setSending(true)} disabled={unresolved.length === 0}>
                <Icon name="paperplane" size={14} />
                {devCopy.notes.send}
              </button>
            ) : null}
          </div>
        ) : null}
        {off.length > 0 ? (
          <DetailSection title={devCopy.notes.offDiff} count={off.length} bare>
            <div className="dev-notes-off">
              {off.map((note) => (
                <NoteCard key={note.id} note={note} actions={noteActions} withPath />
              ))}
            </div>
          </DetailSection>
        ) : null}
        {totalFiles === 0 && !changes.committed.truncated && !changes.uncommitted.truncated ? (
          <p className="dev-card__empty">{changesCopy.nothing}</p>
        ) : (
          LISTS.map((list) => (
            <ListSection
              key={list}
              name={list}
              list={changes[list]}
              selection={selection?.list === list ? selection.at : null}
              pinned={placements.get(list)?.byRow ?? new Map()}
              noteActions={noteActions}
              isOpen={(path) => isOpen(list, path)}
              onToggle={(path) => toggle(list, path)}
              onSelect={(changed, hunk, line, extend) =>
                setSelection((current) => {
                  const next = selectLine(current?.list === list ? current.at : null, changed, hunk, line, extend);
                  return next ? { list, at: next } : null;
                })
              }
              onClearSelection={() => setSelection(null)}
              onAddNote={(s) => {
                setComposing({
                  kind: 'new',
                  draft: { list, path: s.path, side: s.side, start_line: s.start, end_line: s.end, changes: changes.id },
                });
                setSelection(null);
              }}
            />
          ))
        )}
        <p className="t-caption t-secondary changes__footnote">{devCopy.notes.footnote}</p>
      </>
    );
  }

  return (
    <div className="transcript changes-view">
      <div className="transcript__toolbar" role="toolbar" aria-label={changesCopy.title}>
        <Link to={paths.session(sessionId)} className="button button--plain transcript__back" aria-label={changesCopy.backLabel}>
          <Icon name="back" size={13} />
          {changesCopy.back}
        </Link>
      </div>
      <div className="transcript__scroll">
        <div className="changes">
          <p className="t-kicker">{session ? sessionTitle(session) : sessionsCopy.title}</p>
          <div className="changes__head">
            <h1 className="t-title2">{changesCopy.title}</h1>
            {data?.runner === 'ready' ? (
              <PendingButton
                pending={refreshing}
                expecting="seconds"
                stage={changesCopy.refreshing}
                stages={[changesCopy.refreshing]}
                onClick={() => void refresh()}
              >
                <Icon name="refresh" size={14} />
                {changesCopy.refresh}
              </PendingButton>
            ) : null}
          </div>
          {changes ? <ChangesMeta changes={changes} now={now} /> : null}
          {data ? <RunnerLine data={data} refreshing={refreshing} error={refreshError} /> : null}
          {body}
        </div>
      </div>
      {composing ? (
        <NoteComposer
          composing={composing}
          onCancel={() => setComposing(null)}
          onSave={(text) => {
            setComposing(null);
            if (composing.kind === 'new') void save({ ...composing.draft, text });
            else if (text !== composing.note.text) writes.change(composing.note as ChangeNote, { text });
          }}
        />
      ) : null}
      {sending ? (
        <DraftSheet
          load={loadDraft}
          topic="notes"
          subject={devCopy.notes.sendSubject(unresolved.length, new Set(unresolved.map((n) => n.path)).size)}
          onSent={(draft) => {
            if (!draft.notes?.length) return;
            void markChangeNotesSent(hub, sessionId, draft.notes)
              .catch(() => undefined)
              .finally(() => void queryClient.invalidateQueries({ queryKey: key }));
          }}
          onClose={() => setSending(false)}
        />
      ) : null}
    </div>
  );
}

function toSessionDraft(
  draft: Awaited<ReturnType<typeof draftChangeNotes>>,
  session: SessionSummary | null,
): SessionDraft {
  // The sheet names the session it sends to; the draft only carries its id.
  const target = session && session.id === draft.session_id ? session : ({ id: draft.session_id, title: null, machine: '' } as unknown as SessionSummary);
  return {
    topic: 'notes',
    text: draft.text,
    repo: null,
    branch: null,
    session: target,
    start: null,
    reason: null,
    can_send: draft.can_send,
    refusal: draft.refusal,
    notes: draft.notes,
  };
}

function findTarget(changes: Changes, wanted: string): { list: ChangeListName; path: string } | null {
  for (const list of LISTS) {
    const path = matchFile(changes[list].files.map((f) => f.path), wanted);
    if (path) return { list, path };
  }
  return null;
}

function ChangesMeta({ changes, now }: { changes: Changes; now: Date }) {
  const reported = parseInstant(changes.reported_at);
  const since =
    changes.base_ref === 'start' ? changesCopy.sinceStart : changes.base_ref ? changesCopy.since(changes.base_ref) : changesCopy.noBase;
  return (
    <p className="changes__meta t-caption t-secondary">
      {changes.branch ? <span className="t-mono">{changesCopy.branch(changes.branch)}</span> : null}
      <span>{since}</span>
      {changes.head ? <span className="t-mono">{changesCopy.head(changes.head.slice(0, 7))}</span> : null}
      {reported ? <span>{changesCopy.updated(agoAge(reported, now))}</span> : null}
    </p>
  );
}

/** What the runner says, inline: an update needed, the computer not answering, a read that failed. */
function RunnerLine({ data, refreshing, error }: { data: SessionChanges; refreshing: boolean; error: string | null }) {
  let text: string | null = null;
  let alert = false;
  if (error) {
    text = error;
    alert = true;
  } else if (data.runner === 'needs_update') {
    text = data.changes ? changesCopy.needsUpdate : null;
  } else if (data.runner === 'offline' || data.runner === 'none') {
    text = data.changes ? changesCopy.offline : null;
  } else if (!refreshing && data.request) {
    const request = data.request;
    if (request.state === 'failed') {
      text = changesCopy.failed(request.detail);
      alert = true;
    } else if (request.state === 'expired') {
      text = changesCopy.expired;
      alert = true;
    } else if (request.state === 'queued' || request.state === 'sent') {
      text = changesCopy.waiting;
    }
  }
  if (!text) return null;
  return (
    <p className={`changes__runner${alert ? ' changes__runner--alert' : ''}`} role={alert ? 'alert' : 'status'}>
      <Icon name={alert ? 'attention' : 'info'} size={14} />
      <span>{text}</span>
    </p>
  );
}

function ListSection({
  name,
  list,
  selection,
  pinned,
  noteActions,
  isOpen,
  onToggle,
  onSelect,
  onClearSelection,
  onAddNote,
}: {
  name: ChangeListName;
  list: ChangeList;
  selection: Selection | null;
  pinned: Map<string, Shown[]>;
  noteActions: NoteActions<Shown>;
  isOpen: (path: string) => boolean;
  onToggle: (path: string) => void;
  onSelect: (file: ChangeFile, hunk: DiffHunk, line: NumberedLine, extend: boolean) => void;
  onClearSelection: () => void;
  onAddNote: (selection: Selection) => void;
}) {
  const headingId = useId();
  return (
    <section className="changes__list" aria-labelledby={headingId}>
      <div className="changes__list-head">
        <h2 className="t-headline" id={headingId}>
          {changesCopy[name]}
        </h2>
        <span className="t-caption t-secondary">{changesCopy.listSummary(list.changed_files, list.additions, list.deletions)}</span>
      </div>
      {list.files.length === 0 && !list.truncated ? <p className="t-secondary">{changesCopy.listEmpty}</p> : null}
      {list.files.map((file) => {
        const open = isOpen(file.path);
        return (
          <div key={file.path} className="changes__file" id={anchorOf(name, file.path)}>
            <button
              type="button"
              className="button button--plain changes__file-head"
              aria-expanded={open}
              aria-label={open ? changesCopy.collapse(file.path) : changesCopy.expand(file.path)}
              onClick={() => onToggle(file.path)}
            >
              <Icon name={open ? 'chevronDown' : 'chevronRight'} size={12} />
              <span className="t-mono changes__file-path">{file.path}</span>
              <FileCounts file={file} />
            </button>
            {open ? (
              file.image ? (
                <ImageCompare file={file} />
              ) : (
                <FileDiff
                  file={file}
                  bare
                  asks={false}
                  notes
                  selection={selection?.path === file.path ? selection : null}
                  pinned={pinned}
                  noteActions={noteActions}
                  cutText={changesCopy.fileCut}
                  onSelect={(hunk, line, extend) => onSelect(file, hunk, line, extend)}
                  onClearSelection={onClearSelection}
                  onAddNote={onAddNote}
                  onExplain={() => undefined}
                  onAsk={() => undefined}
                />
              )
            ) : null}
          </div>
        );
      })}
      {list.truncated ? <p className="field__help">{changesCopy.truncated}</p> : null}
    </section>
  );
}

function ImageCompare({ file }: { file: ChangeFile }) {
  const image = file.image!;
  const side = (data: string | null, label: string, missing: string) => (
    <figure className="changes__image">
      <figcaption className="t-caption t-secondary">{label}</figcaption>
      {data ? (
        <img src={`data:${image.type};base64,${data}`} alt={changesCopy.imageAlt(file.path, label)} />
      ) : (
        <p className="changes__image-missing t-secondary">{missing}</p>
      )}
    </figure>
  );
  return (
    <div className="changes__images">
      {side(image.before, changesCopy.before, changesCopy.imageAdded)}
      {side(image.after, changesCopy.after, changesCopy.imageRemoved)}
    </div>
  );
}
