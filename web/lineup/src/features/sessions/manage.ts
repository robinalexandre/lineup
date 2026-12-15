/**
 * Renaming, pinning, archiving, annotating and deleting a session (docs/hub-api.md §8.3, feature
 * `sessions_manage`). A change shows on the cached detail at once and the lists are read again once
 * the hub took it; a refusal puts it back with its toast (DESIGN §4.5).
 */

import type { SessionSummary } from '../../api/overview';
import { hub } from '../../api/hub';
import { deleteSession, manageSession, type SessionChanges, type SessionDetail } from '../../api/sessions';
import { useOptimistic } from '../../shared/optimistic';
import { manageCopy } from './manageCopy';

const LISTS = [['sessions']] as const;

/** The summary as a change leaves it. */
export function changed(session: SessionSummary, changes: SessionChanges): SessionSummary {
  return {
    ...session,
    title: changes.title === undefined ? session.title : (changes.title ?? session.title),
    pinned: changes.pinned ?? session.pinned,
    archived: changes.archived ?? session.archived,
    done_means: changes.done_means === undefined ? session.done_means : changes.done_means,
    has_note: changes.note === undefined ? session.has_note : Boolean(changes.note?.trim()),
  };
}

export function useSessionManage(sessionId: string) {
  const optimistic = useOptimistic();
  const write = (label: string, changes: SessionChanges) =>
    optimistic(label, {
      key: ['sessions', 'detail', sessionId],
      apply: (detail: SessionDetail) => ({
        ...detail,
        session: changed(detail.session, changes),
        note: changes.note === undefined ? detail.note : (changes.note ?? ''),
      }),
      send: () => manageSession(hub, sessionId, changes),
      settle: (_: SessionDetail, answer: SessionDetail) => answer,
      invalidate: [...LISTS.map((key) => [...key])],
    });
  return {
    rename: (title: string | null) => write(manageCopy.writeTitle, { title }),
    pin: (pinned: boolean) => write(manageCopy.writePin, { pinned }),
    archive: (archived: boolean) => write(manageCopy.writeArchive, { archived }),
    details: (changes: Pick<SessionChanges, 'note' | 'done_means' | 'title'>) => write(manageCopy.writeNote, changes),
    remove: () =>
      optimistic(manageCopy.writeDelete, {
        key: ['sessions', 'detail', sessionId],
        apply: (detail: SessionDetail) => detail,
        send: () => deleteSession(hub, sessionId),
        invalidate: [...LISTS.map((key) => [...key])],
      }),
  };
}
