/**
 * Réglages › Sessions: what the next worktree clean-up pass does on one computer, read-only. The
 * switch and the archive script are set on the computer with the runner's own CLI; the app never
 * changes them (docs/hub-api.md §8.4, "Worktrees").
 */

import { useId } from 'react';
import type { CleanupWorktree, MachineCleanup } from '../../../api/sessionsRemote';
import { agoAge, parseInstant } from '../../../shared/format';
import { remoteCopy } from './copy';

export function CleanupPreview({ cleanup, now }: { cleanup: MachineCleanup; now: Date }) {
  const copy = remoteCopy.settings.cleanup;
  const titleId = useId();
  const reported = parseInstant(cleanup.reported_at);
  const status = cleanup.removal === 'on' ? copy.on : cleanup.removal === 'off' ? copy.off : copy.preview;
  const removed = cleanup.worktrees.filter((worktree) => worktree.remove);
  const kept = cleanup.worktrees.filter((worktree) => !worktree.remove);
  return (
    <div className="remote-cleanup" role="group" aria-labelledby={titleId}>
      <p className="remote-cleanup__title" id={titleId}>
        {copy.title}
      </p>
      <p className="t-footnote t-secondary">{status}</p>
      {reported ? <p className="t-footnote t-secondary">{copy.reported(agoAge(reported, now))}</p> : null}
      {cleanup.worktrees.length === 0 ? (
        <p className="t-footnote t-secondary">{copy.empty}</p>
      ) : (
        <>
          {removed.length > 0 ? <WorktreeList label={copy.willRemove} worktrees={removed} /> : null}
          {kept.length > 0 ? <WorktreeList label={copy.kept} worktrees={kept} /> : null}
        </>
      )}
      <p className="t-footnote t-secondary">{copy.hint}</p>
    </div>
  );
}

function WorktreeList({ label, worktrees }: { label: string; worktrees: CleanupWorktree[] }) {
  const id = useId();
  return (
    <div className="remote-cleanup__group">
      <p className="t-footnote remote-cleanup__label" id={id}>
        {label}
      </p>
      <ul className="remote-cleanup__list" aria-labelledby={id}>
        {worktrees.map((worktree) => (
          <li key={worktree.id}>
            <span className="remote-cleanup__name">{worktreeName(worktree)}</span>
            {worktreeNotes(worktree).map((note) => (
              <span className="t-footnote t-secondary" key={note}>
                {note}
              </span>
            ))}
          </li>
        ))}
      </ul>
    </div>
  );
}

function worktreeName(worktree: CleanupWorktree): string {
  return [worktree.repo, worktree.branch].filter((part): part is string => !!part).join(' · ') || worktree.id;
}

function worktreeNotes(worktree: CleanupWorktree): string[] {
  const copy = remoteCopy.settings.cleanup;
  if (worktree.remove) {
    if (worktree.archive === 'pending') return [copy.archiveRuns];
    if (worktree.archive === 'failed' || worktree.archive === 'timeout') return [copy.archiveFailed];
    return [];
  }
  if (worktree.kept === 'archive_failed') return [copy.archiveFailed];
  return [copy.reasons[worktree.kept ?? ''] ?? copy.keptFallback];
}
