/**
 * A GitHub PR's changed files (DESIGN §6.3, the native `PullRequestFilesView`): each file's hunks
 * at the PR's head commit as the hub reads them on GitHub (`GET /dev/prs/{id}/files`,
 * docs/hub-api.md §7.1). On a hunk, "Expliquer" and "Demander…" prepare a question for the PR's
 * session (§8.5, topic `hunk`); nothing leaves before the user's tap in the sheet.
 *
 * With the hub's `dev_pr_notes` (§7.6), a line's number selects it (another one, or a shift-click,
 * makes a range) and "Ajouter une note" pins the user's own note under it, kept on the hub for
 * every device; "Envoyer les notes…" sends the unresolved ones to the session as one message.
 *
 * The diff, the selection, the note cards, the composer and the note writes are shared with a
 * session's changes (`sessions/changes`, docs/hub-api.md §8.12).
 */

import { useQuery, useQueryClient, type QueryKey } from '@tanstack/react-query';
import { useEffect, useId, useMemo, useRef, useState } from 'react';
import { Link } from 'react-router';
import { newIdempotencyKey } from '../../api/client';
import {
  prFilesQuery,
  prViewedQuery,
  setFilesViewed,
  type ChangedFile,
  type DiffHunk,
  type PullRequest,
  type ViewedFiles,
} from '../../api/dev';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  addNote,
  deleteNote,
  NOTE_CHARS,
  NOTE_LINES,
  notesKey,
  offersPrNotes,
  prNotesQuery,
  updateNote,
  type NewNote,
  type NoteSide,
  type PrNote,
} from '../../api/prNotes';
import { offersHunkQuestions, offersPrViewed, offersSessionFeedback, serverCode, type HunkRef } from '../../api/sessionFeedback';
import { paths } from '../../app/links';
import { EmptyState, SkeletonRow } from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { agoAge, parseInstant } from '../../shared/format';
import { mutateOptimistic, rollbackReason, useOptimistic, type OptimisticResult } from '../../shared/optimistic';
import { ActionBar, Caption, DetailHeader, DetailSection, HostChip, Modal } from './components';
import { useDevCommands } from './commands';
import { devCopy, prExtrasCopy } from './copy';
import { isFinal, prRef } from './model';
import { useConversation } from './PrConversation';
import { Discardable } from './sheets';

export interface NumberedLine {
  kind: 'context' | 'add' | 'del' | 'note';
  old: number | null;
  new: number | null;
  text: string;
}

/** A hunk's lines with their old and new numbers, counted from its header. */
export function numberedLines(hunk: DiffHunk): NumberedLine[] {
  let old = hunk.old_start;
  let next = hunk.new_start;
  return hunk.lines.map((line) => {
    const mark = line.charAt(0);
    const text = line.slice(1);
    if (mark === '+') return { kind: 'add', old: null, new: next++, text };
    if (mark === '-') return { kind: 'del', old: old++, new: null, text };
    if (mark === '\\') return { kind: 'note', old: null, new: null, text: line.slice(1).trim() };
    return { kind: 'context', old: old++, new: next++, text };
  });
}

/** The side and number a line is selected by: a removed line by its old number. */
function sideOf(line: NumberedLine): { side: NoteSide; number: number } | null {
  if (line.kind === 'note') return null;
  if (line.kind === 'del') return line.old === null ? null : { side: 'LEFT', number: line.old };
  return line.new === null ? null : { side: 'RIGHT', number: line.new };
}

/** "Lignes 12 à 14", "Ligne 3 de l’ancienne version". */
export function notePlace(side: NoteSide, start: number, end: number): string {
  const c = devCopy.notes;
  if (side === 'LEFT') return start === end ? c.oldLine(start) : c.oldLines(start, end);
  return start === end ? c.line(start) : c.lines(start, end);
}

export interface Selection {
  path: string;
  hunk: number;
  side: NoteSide;
  anchor: number;
  start: number;
  end: number;
  clamped: boolean;
}

/** The selection after a tap on a line's number (shift: extend it), capped at `NOTE_LINES`. */
export function selectLine(
  current: Selection | null,
  file: ChangedFile,
  hunk: DiffHunk,
  line: NumberedLine,
  extend: boolean,
): Selection | null {
  const at = sideOf(line);
  if (!at) return current;
  const same = current && current.path === file.path && current.hunk === hunk.index && current.side === at.side;
  if (same && current.start === current.end && current.start === at.number && !extend) return null;
  if (same && (extend || current.start === current.end)) {
    let from = Math.min(current.anchor, at.number);
    let to = Math.max(current.anchor, at.number);
    const clamped = to - from + 1 > NOTE_LINES;
    if (clamped) {
      if (at.number < current.anchor) from = current.anchor - NOTE_LINES + 1;
      else to = current.anchor + NOTE_LINES - 1;
    }
    return { ...current, start: from, end: to, clamped };
  }
  return { path: file.path, hunk: hunk.index, side: at.side, anchor: at.number, start: at.number, end: at.number, clamped: false };
}

export type NotePlace = Pick<PrNote, 'path' | 'side' | 'start_line' | 'end_line'>;

/** A note as the screen shows it: from the hub, or written here and refused. */
export type ShownNote<N extends PrNote = PrNote, D = NewNote> = N & {
  failure?: { error: unknown; draft: D; key: string };
};

export type Composing<D extends NotePlace = Omit<NewNote, 'text'>> =
  | { kind: 'new'; draft: D }
  | { kind: 'edit'; note: PrNote };

/** A note written here, shown at once while the hub has not answered. */
export function pendingNote(id: string, draft: NotePlace & { text: string; head: string }): PrNote {
  const at = new Date().toISOString();
  return {
    id,
    path: draft.path,
    side: draft.side,
    start_line: draft.start_line,
    end_line: draft.end_line,
    text: draft.text,
    head: draft.head,
    code: [],
    outdated: false,
    resolved: false,
    resolved_at: null,
    sent_at: null,
    sent_count: 0,
    created_at: at,
    updated_at: at,
    pending: true,
  };
}

type NotePatch = { text?: string; resolved?: boolean };

/**
 * Writes on notes kept in a query whose answer holds `notes`: a new note shown at once (kept on
 * screen with its draft when the hub refuses it), resolve / edit / delete optimistic.
 */
export function useNoteWrites<N extends PrNote, D extends NotePlace & { text: string }>(options: {
  key: QueryKey;
  add: (draft: D, key: string) => Promise<N>;
  update: (id: string, patch: NotePatch) => Promise<N>;
  remove: (id: string) => Promise<void>;
  pending: (draft: D, id: string) => N;
}) {
  type Holder = { notes: N[] };
  const { key } = options;
  const queryClient = useQueryClient();
  const optimistic = useOptimistic();
  const [failed, setFailed] = useState<ShownNote<N, D>[]>([]);

  const save = async (draft: D, idempotency = newIdempotencyKey(), retryOf?: string): Promise<OptimisticResult<N>> => {
    if (retryOf) setFailed((list) => list.filter((n) => n.id !== retryOf));
    const temp = options.pending(draft, retryOf ?? `tmp_${idempotency}`);
    const result = await mutateOptimistic<Holder, N>(queryClient, {
      key,
      apply: (d) => ({ ...d, notes: [...d.notes, temp] }),
      send: () => options.add(draft, idempotency),
      settle: (d, note) => ({ ...d, notes: d.notes.map((n) => (n.id === temp.id ? note : n)) }),
      rollback: (d) => ({ ...d, notes: d.notes.filter((n) => n.id !== temp.id) }),
    });
    if (!result.ok) {
      setFailed((list) => [...list, { ...temp, pending: false, failure: { error: result.error, draft, key: idempotency } }]);
    }
    return result;
  };

  const change = (note: N, patch: NotePatch) =>
    void optimistic(devCopy.notes.rollback, {
      key,
      apply: (d: Holder) => ({
        ...d,
        notes: d.notes.map((n) =>
          n.id === note.id
            ? { ...n, ...patch, ...(patch.resolved !== undefined ? { resolved_at: patch.resolved ? nowIso() : null } : {}) }
            : n,
        ),
      }),
      send: () => options.update(note.id, patch),
      settle: (d: Holder, answer: N) => ({ ...d, notes: d.notes.map((n) => (n.id === answer.id ? answer : n)) }),
      rollback: (d: Holder, before: Holder) => {
        const old = before.notes.find((n) => n.id === note.id);
        return old ? { ...d, notes: d.notes.map((n) => (n.id === note.id ? old : n)) } : d;
      },
    });

  const remove = (note: ShownNote<N, D>) => {
    if (note.failure) {
      setFailed((list) => list.filter((n) => n.id !== note.id));
      return;
    }
    void optimistic(devCopy.notes.rollback, {
      key,
      apply: (d: Holder) => ({ ...d, notes: d.notes.filter((n) => n.id !== note.id) }),
      send: () => options.remove(note.id),
      rollback: (d: Holder, before: Holder) => {
        if (d.notes.some((n) => n.id === note.id)) return d;
        const index = before.notes.findIndex((n) => n.id === note.id);
        const notes = [...d.notes];
        notes.splice(index < 0 ? notes.length : Math.min(index, notes.length), 0, note);
        return { ...d, notes };
      },
    });
  };

  return { failed, save, change, remove };
}

/** Where each note sits: under a row of a shown hunk, or off the diff. */
export function placeNotes<N extends ShownNote<PrNote, unknown>>(notes: N[], files: ChangedFile[]) {
  const byRow = new Map<string, N[]>();
  const placed = new Set<string>();
  const wanted = new Map<string, N[]>();
  for (const note of notes) {
    if (note.outdated) continue;
    const key = `${note.path}|${note.side}|${note.end_line}`;
    wanted.set(key, [...(wanted.get(key) ?? []), note]);
  }
  for (const file of files) {
    for (const hunk of file.hunks) {
      numberedLines(hunk).forEach((line, index) => {
        const here: N[] = [];
        if (line.new !== null && line.kind !== 'del') here.push(...(wanted.get(`${file.path}|RIGHT|${line.new}`) ?? []));
        if (line.old !== null && line.kind !== 'add') here.push(...(wanted.get(`${file.path}|LEFT|${line.old}`) ?? []));
        const fresh = here.filter((n) => !placed.has(n.id));
        if (fresh.length === 0) return;
        fresh.forEach((n) => placed.add(n.id));
        byRow.set(`${file.path}#${hunk.index}#${index}`, fresh);
      });
    }
  }
  return { byRow, off: notes.filter((n) => !placed.has(n.id)) };
}

const nowIso = () => new Date().toISOString();

export function PullRequestFiles({ pr }: { pr: PullRequest }) {
  const commands = useDevCommands();
  const queryClient = useQueryClient();
  const query = useQuery(prFilesQuery(hub, pr.id, pr.updated ?? ''));
  const c = commands.pr(pr);
  const final = isFinal(pr.status);
  const asks = offersHunkQuestions() && !final;
  const data = query.data;
  // Line comments, where the server may act on this PR (§7.4).
  const comments = useConversation(pr).data?.can_act === true && !final;
  const offline = isHubError(query.error, 'offline') || isHubError(query.error, 'timeout');

  const notesOn = offersPrNotes();
  const writes = notesOn && !final;
  const notesQuery = useQuery({ ...prNotesQuery(hub, pr.id), enabled: notesOn });
  const writesOn = useNoteWrites<PrNote, NewNote>({
    key: notesKey(pr.id),
    add: (draft, key) => addNote(hub, pr.id, draft, key),
    update: (id, patch) => updateNote(hub, pr.id, id, patch),
    remove: (id) => deleteNote(hub, pr.id, id),
    pending: (draft, id) => pendingNote(id, draft),
  });
  const failed = writesOn.failed;
  const [selection, setSelection] = useState<Selection | null>(null);
  const [composing, setComposing] = useState<Composing | null>(null);
  const [hideResolved, setHideResolved] = useState(false);
  const hideId = useId();

  // Files read again (a push, a reload): the notes too, for what other devices wrote.
  const lastFetched = useRef<string | null | undefined>(undefined);
  const fetched = data?.fetched;
  useEffect(() => {
    if (fetched === undefined) return;
    if (lastFetched.current !== undefined && lastFetched.current !== fetched && notesOn) {
      void queryClient.invalidateQueries({ queryKey: notesKey(pr.id) });
    }
    lastFetched.current = fetched;
  }, [fetched, notesOn, pr.id, queryClient]);

  const listing = notesQuery.data;
  const allNotes: ShownNote[] = useMemo(() => [...(listing?.notes ?? []), ...failed], [listing, failed]);
  const shownNotes = hideResolved ? allNotes.filter((n) => !n.resolved) : allNotes;
  const placeable = data && listing && (listing.head === null || listing.head === data.head);
  const placement = useMemo(
    () => (data && placeable ? placeNotes(shownNotes, data.files) : { byRow: new Map<string, ShownNote[]>(), off: shownNotes }),
    [data, placeable, shownNotes],
  );
  const saved = listing?.notes ?? [];
  const unresolved = saved.filter((n) => !n.resolved && !n.pending);
  const resolvedCount = saved.filter((n) => n.resolved).length;
  const sends = notesOn && !final && offersSessionFeedback();

  const viewedOn = offersPrViewed() && pr.host === 'github';
  const viewedKey = prViewedQuery(hub, pr.id).queryKey;
  const viewedQuery = useQuery({ ...prViewedQuery(hub, pr.id), enabled: viewedOn });
  const viewedPaths = useMemo(() => new Set(viewedQuery.data?.viewed ?? []), [viewedQuery.data]);
  const toggleViewed = async (path: string, value: boolean, head: string) => {
    const before = queryClient.getQueryData<ViewedFiles>(viewedKey);
    const current = before?.viewed ?? [];
    queryClient.setQueryData<ViewedFiles>(viewedKey, {
      head,
      truncated: before?.truncated ?? false,
      viewed: value ? [...current, path] : current.filter((other) => other !== path),
    });
    try {
      const answer = await setFilesViewed(hub, pr.id, head, [path], value);
      queryClient.setQueryData<ViewedFiles>(viewedKey, { head, truncated: before?.truncated ?? false, viewed: answer.viewed });
    } catch (error) {
      void queryClient.invalidateQueries({ queryKey: viewedKey });
      commands.actions.failed(error);
    }
  };

  const reload = () => {
    void query.refetch();
    void notesQuery.refetch();
    if (viewedOn) void viewedQuery.refetch();
  };

  const select = (file: ChangedFile, hunk: DiffHunk, line: NumberedLine, extend: boolean) =>
    setSelection((current) => selectLine(current, file, hunk, line, extend));

  const save = writesOn.save;
  const change = writesOn.change;

  const noteActions: NoteActions = {
    resolve: (note) => change(note, { resolved: !note.resolved }),
    edit: (note) => setComposing({ kind: 'edit', note }),
    remove: writesOn.remove,
    retry: (note) => note.failure && void save(note.failure.draft, note.failure.key, note.id),
    reload,
  };

  const sendNotes = () => {
    const files = new Set(unresolved.map((n) => n.path)).size;
    commands.ui.open({
      kind: 'toSession',
      request: { about: { kind: 'pr', id: pr.id }, topic: 'notes', subject: devCopy.notes.sendSubject(unresolved.length, files) },
    });
  };

  return (
    <article className="dev-detail">
      <ActionBar
        title={devCopy.files.title}
        primary={{ label: devCopy.action.openGithub, onClick: () => commands.actions.open(`${pr.url}/files`) }}
        entries={[{ label: devCopy.files.reload, onSelect: reload }]}
      />
      <Link to={paths.pr(pr.id)} className="button button--plain dev-back">
        <Icon name="back" size={14} />
        {devCopy.check.backTo(prRef(pr))}
      </Link>
      <DetailHeader title={devCopy.files.title} subtitle={`${prRef(pr)} · ${pr.source} → ${pr.target}`}>
        <HostChip host={pr.host} />
      </DetailHeader>
      {data ? (
        <>
          <p className="t-caption dev-files__summary">
            {devCopy.files.summary(data.changed_files, data.head.slice(0, 7))}
          </p>
          {notesOn && allNotes.length > 0 ? (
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
                <button type="button" className="button button--primary" onClick={sendNotes} disabled={unresolved.length === 0}>
                  <Icon name="paperplane" size={14} />
                  {devCopy.notes.send}
                </button>
              ) : null}
            </div>
          ) : null}
          {placement.off.length > 0 ? (
            <DetailSection title={devCopy.notes.offDiff} count={placement.off.length} bare>
              <div className="dev-notes-off">
                {placement.off.map((note) => (
                  <NoteCard key={note.id} note={note} actions={noteActions} withPath />
                ))}
              </div>
            </DetailSection>
          ) : null}
          {data.files.length === 0 ? <p className="dev-card__empty">{devCopy.files.none}</p> : null}
          {data.files.map((file) => (
            <FileDiff
              key={file.path}
              file={file}
              asks={asks}
              notes={writes}
              selection={selection?.path === file.path ? selection : null}
              pinned={placement.byRow}
              noteActions={noteActions}
              viewed={
                viewedOn && viewedQuery.data
                  ? {
                      checked: viewedPaths.has(file.path),
                      disabled: !comments,
                      onChange: (value) => void toggleViewed(file.path, value, data.head),
                    }
                  : undefined
              }
              onSelect={(hunk, line, extend) => select(file, hunk, line, extend)}
              onClearSelection={() => setSelection(null)}
              onAddNote={(s) => {
                setComposing({ kind: 'new', draft: { path: s.path, side: s.side, start_line: s.start, end_line: s.end, head: data.head } });
                setSelection(null);
              }}
              onExplain={(hunk) => c.explainHunk(hunkRef(file, hunk, data.head))}
              onAsk={(hunk) => c.askHunk(hunkRef(file, hunk, data.head))}
              onComment={
                comments
                  ? (changed, line) => {
                      const number = line.new ?? line.old ?? 0;
                      setSelection(null);
                      c.comment(
                        { head: data.head, path: changed.path, line: number, side: line.new !== null ? 'RIGHT' : 'LEFT' },
                        devCopy.conversation.onLine(changed.path, number),
                      );
                    }
                  : undefined
              }
            />
          ))}
          {data.truncated ? <Caption icon="dot">{devCopy.files.moreFiles(data.changed_files)}</Caption> : null}
          {asks ? <Caption icon="code">{devCopy.files.asksFootnote}</Caption> : null}
          {viewedOn && viewedQuery.data ? <Caption icon="dot">{prExtrasCopy.viewed.footnote}</Caption> : null}
          {writes ? (
            <Caption icon="comment">{devCopy.notes.footnote}</Caption>
          ) : comments ? (
            <Caption icon="comment">{devCopy.conversation.lineFootnote}</Caption>
          ) : null}
        </>
      ) : query.error ? (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {isHubError(query.error, 'not_github')
            ? devCopy.files.notGithub
            : offline
              ? commonCopy.state.offlineEmpty
              : isHubError(query.error)
                ? errorMessage(query.error)
                : commonCopy.error.unknown}
        </EmptyState>
      ) : (
        <ul className="list-section__rows" aria-busy="true" aria-label={devCopy.files.loading}>
          {[0, 1, 2, 3].map((seed) => (
            <SkeletonRow key={seed} seed={seed} />
          ))}
        </ul>
      )}
      {composing ? (
        <NoteComposer
          composing={composing}
          onCancel={() => setComposing(null)}
          onSave={(text) => {
            setComposing(null);
            if (composing.kind === 'new') void save({ ...composing.draft, text });
            else if (text !== composing.note.text) change(composing.note, { text });
          }}
        />
      ) : null}
    </article>
  );
}

function hunkRef(file: ChangedFile, hunk: DiffHunk, head: string): HunkRef {
  return { path: file.path, index: hunk.index, head };
}

export interface NoteActions<S extends ShownNote<PrNote, unknown> = ShownNote> {
  resolve: (note: S) => void;
  edit: (note: S) => void;
  remove: (note: S) => void;
  retry: (note: S) => void;
  reload: () => void;
  /** What a note refused because what it was written on moved says; the PR's push by default. */
  movedText?: string;
  /** Moved: offer "Retry" (written again on what is shown now) instead of "Reload". */
  retryWhenMoved?: boolean;
  /** The line above an outdated note's code; null hides it. The PR's commit by default. */
  writtenAt?: (note: S) => string | null;
}

/** The counts on a file's header: its status, + and −. */
export function FileCounts({ file }: { file: ChangedFile }) {
  const status = devCopy.files.status[file.status] ?? devCopy.files.status.changed!;
  return (
    <span className="dev-files__counts t-caption">
      {status} · <span className="tone-text--ok">+{file.additions}</span>{' '}
      <span className="tone-text--attention">−{file.deletions}</span>
    </span>
  );
}

export function FileDiff<S extends ShownNote<PrNote, unknown>>({
  file,
  asks,
  notes,
  selection,
  pinned,
  noteActions,
  onSelect,
  onClearSelection,
  onAddNote,
  onExplain,
  onAsk,
  onComment,
  bare = false,
  cutText = devCopy.files.fileCut,
  viewed,
}: {
  file: ChangedFile;
  asks: boolean;
  /** Line numbers select lines for a note. */
  notes: boolean;
  selection: Selection | null;
  pinned: Map<string, S[]>;
  noteActions: NoteActions<S>;
  onSelect: (hunk: DiffHunk, line: NumberedLine, extend: boolean) => void;
  onClearSelection: () => void;
  onAddNote: (selection: Selection) => void;
  onExplain: (hunk: DiffHunk) => void;
  onAsk: (hunk: DiffHunk) => void;
  onComment?: ((file: ChangedFile, line: NumberedLine) => void) | undefined;
  /** Only the hunks: the caller draws the file's header. */
  bare?: boolean;
  /** Said under a file cut short. */
  cutText?: string;
  /** The file's "viewed" box, synced with GitHub (`dev_pr_viewed`). */
  viewed?: { checked: boolean; disabled: boolean; onChange: (viewed: boolean) => void } | undefined;
}) {
  const gutter = notes || onComment !== undefined;
  const body = (
    <>
      {file.previous_path ? <p className="t-caption dev-files__moved">{devCopy.files.renamedFrom(file.previous_path)}</p> : null}
      {file.no_patch ? <p className="dev-card__empty">{devCopy.files.noPatch}</p> : null}
      {file.hunks.map((hunk) => {
        const selected = selection?.hunk === hunk.index ? selection : null;
        return (
          <div key={hunk.index} className="dev-hunk">
            <div className="dev-hunk__head">
              <span className="dev-hunk__range t-mono">
                {`@@ −${hunk.old_start},${hunk.old_lines} +${hunk.new_start},${hunk.new_lines} @@`}
                {hunk.section ? ` ${hunk.section}` : ''}
              </span>
              {asks ? (
                <span className="dev-hunk__actions">
                  <button
                    type="button"
                    className="button button--plain"
                    onClick={() => onExplain(hunk)}
                    aria-label={devCopy.files.explainLabel(file.path, hunk.new_start)}
                  >
                    {devCopy.files.explain}
                  </button>
                  <button
                    type="button"
                    className="button button--plain"
                    onClick={() => onAsk(hunk)}
                    aria-label={devCopy.files.askLabel(file.path, hunk.new_start)}
                  >
                    {devCopy.files.ask}
                  </button>
                </span>
              ) : null}
            </div>
            <table className="dev-diff t-mono">
              <tbody>
                {numberedLines(hunk).map((line, index) => {
                  const at = sideOf(line);
                  const isSelected =
                    selected !== null && at !== null && at.side === selected.side && at.number >= selected.start && at.number <= selected.end;
                  const here = pinned.get(`${file.path}#${hunk.index}#${index}`);
                  const live = gutter && line.kind !== 'note';
                  return [
                    <tr
                      key={index}
                      className={`dev-diff__line dev-diff__line--${line.kind}${isSelected ? ' dev-diff__line--selected' : ''}`}
                      aria-selected={notes && at ? isSelected : undefined}
                    >
                      <td className="dev-diff__number" aria-hidden="true">
                        {line.old ?? ''}
                      </td>
                      <td className="dev-diff__number" aria-hidden={live ? undefined : 'true'}>
                        {live && notes && at ? (
                          <button
                            type="button"
                            className="button button--plain dev-diff__comment"
                            onClick={(event) => onSelect(hunk, line, event.shiftKey)}
                            aria-pressed={isSelected}
                            aria-label={
                              selected && selected.side === at.side && selected.start === selected.end && selected.start !== at.number
                                ? devCopy.notes.extend(file.path, at.number)
                                : at.side === 'LEFT'
                                  ? devCopy.notes.selectOld(file.path, at.number)
                                  : devCopy.notes.select(file.path, at.number)
                            }
                          >
                            {line.new ?? '·'}
                          </button>
                        ) : live && onComment ? (
                          <button
                            type="button"
                            className="button button--plain dev-diff__comment"
                            onClick={() => onComment(file, line)}
                            aria-label={devCopy.conversation.commentLine(file.path, line.new ?? line.old ?? 0)}
                          >
                            {line.new ?? '·'}
                          </button>
                        ) : (
                          (line.new ?? '')
                        )}
                      </td>
                      <td className="dev-diff__text">
                        {line.kind === 'add' ? <span className="visually-hidden">{devCopy.files.added(line.new ?? 0)}</span> : null}
                        {line.kind === 'del' ? <span className="visually-hidden">{devCopy.files.removed(line.old ?? 0)}</span> : null}
                        <span aria-hidden="true">{line.kind === 'add' ? '+' : line.kind === 'del' ? '−' : ' '}</span>
                        {line.text}
                      </td>
                    </tr>,
                    here ? (
                      <tr key={`${index}-notes`} className="dev-diff__notes">
                        <td colSpan={3}>
                          {here.map((note) => (
                            <NoteCard key={note.id} note={note} actions={noteActions} />
                          ))}
                        </td>
                      </tr>
                    ) : null,
                  ];
                })}
              </tbody>
            </table>
            {selected ? (
              <SelectionBar
                selection={selected}
                onAdd={() => onAddNote(selected)}
                onCancel={onClearSelection}
                onComment={
                  onComment && selected.start === selected.end
                    ? () => {
                        const line = numberedLines(hunk).find((l) => {
                          const at = sideOf(l);
                          return at !== null && at.side === selected.side && at.number === selected.start;
                        });
                        if (line) onComment(file, line);
                      }
                    : undefined
                }
              />
            ) : null}
          </div>
        );
      })}
      {file.truncated ? <p className="field__help">{cutText}</p> : null}
    </>
  );
  if (bare) return body;
  return (
    <DetailSection
      title={file.path}
      bare
      accessory={
        <>
          {viewed ? (
            <label className="t-caption dev-files__viewed">
              <input
                type="checkbox"
                checked={viewed.checked}
                disabled={viewed.disabled}
                aria-label={prExtrasCopy.viewed.labelFor(file.path)}
                onChange={(e) => viewed.onChange(e.target.checked)}
              />{' '}
              {prExtrasCopy.viewed.label}
            </label>
          ) : null}
          <FileCounts file={file} />
        </>
      }
    >
      {body}
    </DetailSection>
  );
}

const NO_NOTES = new Map<string, ShownNote[]>();
const NO_NOTE_ACTIONS: NoteActions = { resolve: () => {}, edit: () => {}, remove: () => {}, retry: () => {}, reload: () => {} };

/** One file's hunks, read only: no question, no note (a race's run, §8.10). */
export function ReadOnlyFileDiff({ file }: { file: ChangedFile }) {
  return (
    <FileDiff
      file={file}
      asks={false}
      notes={false}
      selection={null}
      pinned={NO_NOTES}
      noteActions={NO_NOTE_ACTIONS}
      onSelect={() => {}}
      onClearSelection={() => {}}
      onAddNote={() => {}}
      onExplain={() => {}}
      onAsk={() => {}}
    />
  );
}

function SelectionBar({
  selection,
  onAdd,
  onCancel,
  onComment,
}: {
  selection: Selection;
  onAdd: () => void;
  onCancel: () => void;
  onComment?: (() => void) | undefined;
}) {
  const place = notePlace(selection.side, selection.start, selection.end);
  return (
    <div className="dev-note-bar" role="group" aria-label={devCopy.notes.add}>
      <div className="dev-note-bar__place">
        <p role="status" className="t-caption">
          {devCopy.notes.selection(selection.path, place)}
        </p>
        {selection.clamped ? <p className="field__help">{devCopy.notes.clamped}</p> : null}
      </div>
      <div className="dev-note-bar__actions">
        <button type="button" className="button" onClick={onCancel}>
          {commonCopy.cancel}
        </button>
        {onComment ? (
          <button
            type="button"
            className="button"
            onClick={onComment}
            aria-label={devCopy.conversation.commentLine(selection.path, selection.start)}
          >
            {devCopy.conversation.comment}
          </button>
        ) : null}
        <button type="button" className="button button--primary" onClick={onAdd}>
          {devCopy.notes.add}
        </button>
      </div>
    </div>
  );
}

export function NoteCard<S extends ShownNote<PrNote, unknown>>({
  note,
  actions,
  withPath = false,
}: {
  note: S;
  actions: NoteActions<S>;
  withPath?: boolean;
}) {
  const place = notePlace(note.side, note.start_line, note.end_line);
  const sent = parseInstant(note.sent_at);
  const failure = note.failure;
  const code = failure ? serverCode(failure.error) : null;
  const moved = code === 'head_moved' || code === 'changes_moved';
  const offersReload = moved && !actions.retryWhenMoved;
  const showCode = (withPath || note.outdated) && note.code.length > 0;
  const written = actions.writtenAt ? actions.writtenAt(note) : devCopy.notes.writtenAt(note.head.slice(0, 7));
  const busy = note.pending === true;
  return (
    <article
      className={`dev-note${note.resolved ? ' dev-note--resolved' : ''}${failure ? ' dev-note--failed' : ''}`}
      aria-label={devCopy.notes.cardLabel(note.path, place)}
      aria-busy={busy || undefined}
    >
      <p className="dev-note__head t-caption">
        <span className={withPath ? 't-mono' : undefined}>{withPath ? `${note.path} · ${place}` : place}</span>
        {busy ? <span className="dev-note__mark">{devCopy.notes.saving}</span> : null}
        {note.resolved ? <span className="dev-note__mark tone-text--ok">{devCopy.notes.resolved}</span> : null}
        {note.outdated ? <span className="dev-note__mark tone-text--attention">{devCopy.notes.outdated}</span> : null}
        {sent ? <span className="dev-note__mark">{devCopy.notes.sent(agoAge(sent))}</span> : null}
      </p>
      <p className="dev-note__text">{note.text}</p>
      {showCode ? (
        <>
          {written ? <p className="t-caption dev-note__written">{written}</p> : null}
          <pre className="dev-note__code t-mono">{note.code.join('\n')}</pre>
        </>
      ) : null}
      {failure ? (
        <p className="field__error" role="alert">
          {moved ? (actions.movedText ?? devCopy.notes.headMoved) : `${devCopy.notes.notSaved} ${rollbackReason(failure.error)}`}
        </p>
      ) : null}
      <div className="dev-note__actions">
        {failure ? (
          offersReload ? (
            <button type="button" className="button button--plain" onClick={actions.reload}>
              {devCopy.notes.reload}
            </button>
          ) : (
            <button type="button" className="button button--plain" onClick={() => actions.retry(note)}>
              {commonCopy.retry}
            </button>
          )
        ) : (
          <>
            <button type="button" className="button button--plain" onClick={() => actions.resolve(note)} disabled={busy}>
              {note.resolved ? devCopy.notes.reopen : devCopy.notes.resolve}
            </button>
            <button type="button" className="button button--plain" onClick={() => actions.edit(note)} disabled={busy}>
              {devCopy.notes.edit}
            </button>
          </>
        )}
        <button
          type="button"
          className="button button--plain tone-text--attention"
          onClick={() => actions.remove(note)}
          disabled={busy}
          aria-label={devCopy.notes.delete}
        >
          <Icon name="trash" size={14} />
        </button>
      </div>
    </article>
  );
}

export function NoteComposer({
  composing,
  onCancel,
  onSave,
}: {
  composing: Composing<NotePlace>;
  onCancel: () => void;
  onSave: (text: string) => void;
}) {
  const initial = composing.kind === 'edit' ? composing.note.text : '';
  const [text, setText] = useState(initial);
  const field = useId();
  const counter = useId();
  const where =
    composing.kind === 'edit'
      ? { path: composing.note.path, side: composing.note.side, start: composing.note.start_line, end: composing.note.end_line }
      : { path: composing.draft.path, side: composing.draft.side, start: composing.draft.start_line, end: composing.draft.end_line };
  const left = NOTE_CHARS - text.length;
  const ready = text.trim() !== '' && left >= 0;
  return (
    <Discardable dirty={text !== initial} onClose={onCancel}>
      {(cancel) => (
        <Modal
          title={composing.kind === 'edit' ? devCopy.notes.editTitle : devCopy.notes.newTitle}
          onCancel={cancel}
          footer={
            <>
              <button type="button" className="button" onClick={cancel} data-dismiss>
                {commonCopy.cancel}
              </button>
              <button type="button" className="button button--primary" onClick={() => onSave(text.trim())} disabled={!ready}>
                {devCopy.notes.save}
              </button>
            </>
          }
        >
          <p className="dev-sheet__subject t-mono">{devCopy.notes.subject(where.path, notePlace(where.side, where.start, where.end))}</p>
          <div className="field">
            <label className="field__label" htmlFor={field}>
              {devCopy.notes.label}
            </label>
            <textarea
              id={field}
              className="field__input dev-textarea"
              rows={6}
              value={text}
              maxLength={NOTE_CHARS}
              placeholder={devCopy.notes.placeholder}
              aria-describedby={left < 200 ? counter : undefined}
              onChange={(event) => setText(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === 'Enter' && (event.metaKey || event.ctrlKey) && ready) {
                  event.preventDefault();
                  onSave(text.trim());
                }
              }}
            />
            {left < 200 ? (
              <p id={counter} className="field__help" aria-live="polite">
                {devCopy.notes.left(Math.max(0, left))}
              </p>
            ) : null}
          </div>
        </Modal>
      )}
    </Discardable>
  );
}
