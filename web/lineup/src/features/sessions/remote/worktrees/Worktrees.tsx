/**
 * Réglages › Sessions › a computer's worktrees (`sessions_worktrees`, docs/hub-api.md §8.13):
 * what each one weighs and holds, "Remove now" with a second confirmation when work would be
 * lost, the disk space freed, and the branches the runner kept with "Delete branch". The
 * runner does the work and re-checks it; a forced removal and a branch deletion need a trusted
 * app, here a passkey check.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { hub } from '../../../../api/hub';
import {
  deleteBranch,
  refreshWorktrees,
  removeWorktree,
  type KeptBranch,
  type Lost,
  type ManagedWorktree,
  type ManagedWorktrees,
  type WorktreeRequest,
} from '../../../../api/sessionsWorktrees';
import type { RemoteMachine } from '../../../../api/sessionsRemote';
import { agoAge, number, parseInstant } from '../../../../shared/format';
import { remoteErrorText } from '../model';
import { trusted } from '../queries';
import { useManagedWorktrees, WORKTREES_KEY, worktreesOffered } from './queries';
import { worktreesCopy } from './copy';
import { PendingButton } from '../../../../design/PendingButton';

const UNITS = ['B', 'KB', 'MB', 'GB', 'TB'];

export function bytesText(bytes: number): string {
  let value = bytes;
  let unit = 0;
  while (value >= 1000 && unit < UNITS.length - 1) {
    value /= 1000;
    unit += 1;
  }
  return `${number(value, unit === 0 || value >= 100 ? 0 : 1)} ${UNITS[unit]}`;
}

const pending = (request: WorktreeRequest | undefined): boolean => request?.state === 'queued' || request?.state === 'sent';
const lastFor = (requests: WorktreeRequest[], target: string): WorktreeRequest | undefined =>
  requests.find((request) => request.target === target);
const BLOCKED = ['open_session', 'locked', 'other_branch', 'unknown'];

function failureText(request: WorktreeRequest): string {
  const copy = worktreesCopy;
  const code = request.state === 'expired' ? 'expired' : (request.code ?? '');
  return copy.failures[code] ?? copy.failedFallback;
}

export function WorktreesPanel({ machine, now }: { machine: RemoteMachine; now: Date }) {
  const copy = worktreesCopy;
  const [open, setOpen] = useState(false);
  const panelId = useId();
  if (!machine.runner || !worktreesOffered()) return null;
  return (
    <div className="remote-worktrees">
      <button
        type="button"
        className="button button--plain"
        aria-expanded={open}
        aria-controls={panelId}
        onClick={() => setOpen((value) => !value)}
      >
        {open ? copy.hide : copy.show}
      </button>
      {open ? (
        <div id={panelId}>
          <WorktreesBody machine={machine.machine} now={now} />
        </div>
      ) : null}
    </div>
  );
}

function WorktreesBody({ machine, now }: { machine: string; now: Date }) {
  const copy = worktreesCopy;
  const titleId = useId();
  const queryClient = useQueryClient();
  const query = useManagedWorktrees(machine, true);
  const [confirming, setConfirming] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const reload = () => queryClient.invalidateQueries({ queryKey: [...WORKTREES_KEY, machine] });
  const run = async (work: () => Promise<unknown>) => {
    setProblem(null);
    try {
      await work();
    } catch (error) {
      setProblem(remoteErrorText(error));
    }
    setConfirming(null);
    await reload();
  };

  const data = query.data;
  if (query.isPending) return <p className="t-footnote t-secondary">{copy.loading}</p>;
  if (query.isError) return <p className="t-footnote t-secondary">{remoteErrorText(query.error)}</p>;
  if (!data) return null;
  const listing = data.requests.find((request) => request.kind === 'list');
  const refreshing = pending(listing);
  const reported = parseInstant(data.reported_at);
  const freed = data.requests
    .filter((request) => request.kind === 'remove' && request.state === 'done')
    .reduce((sum, request) => sum + (request.freed_bytes ?? 0), 0);
  const notices = [
    data.runner === 'needs_update' ? copy.needsUpdate : null,
    data.runner === 'offline' ? copy.offline : null,
    data.manage === 'off' ? copy.manageOff : null,
  ].filter((line): line is string => line !== null);
  const canAsk = data.runner === 'ready';

  return (
    <div className="remote-worktrees__body" role="group" aria-labelledby={titleId}>
      <p className="remote-cleanup__title" id={titleId}>
        {copy.title}
      </p>
      {notices.map((line) => (
        <p className="t-footnote t-secondary" key={line}>
          {line}
        </p>
      ))}
      <p className="t-footnote t-secondary">{reported ? copy.reported(agoAge(reported, now)) : copy.neverListed}</p>
      {freed > 0 ? <p className="t-footnote">{copy.freedTotal(bytesText(freed))}</p> : null}
      {problem ? (
        <p className="assistant__problem" role="alert">
          {problem}
        </p>
      ) : null}
      <div>
        <button
          type="button"
          className="button"
          disabled={!canAsk || refreshing}
          aria-busy={refreshing}
          onClick={() => void run(() => refreshWorktrees(hub, machine))}
        >
          {refreshing ? copy.refreshing : copy.refresh}
        </button>
      </div>
      {data.worktrees.length === 0 && reported ? <p className="t-footnote t-secondary">{copy.empty}</p> : null}
      {data.worktrees.length > 0 ? (
        <ul className="remote-cleanup__list">
          {data.worktrees.map((worktree) => (
            <WorktreeRow
              key={worktree.id}
              worktree={worktree}
              request={lastFor(data.requests, worktree.id)}
              now={now}
              enabled={canAsk && data.manage !== 'off'}
              confirming={confirming === worktree.id}
              onAsk={() => setConfirming(worktree.id)}
              onCancel={() => setConfirming(null)}
              onRemove={(force) =>
                void run(() => trusted(() => removeWorktree(hub, machine, worktree.id, force)))
              }
            />
          ))}
        </ul>
      ) : null}
      <KeptBranches
        data={data}
        enabled={canAsk && data.manage !== 'off'}
        confirming={confirming}
        onAsk={setConfirming}
        onCancel={() => setConfirming(null)}
        onDelete={(id) => void run(() => trusted(() => deleteBranch(hub, machine, id)))}
      />
    </div>
  );
}

function lostLines(lost: Lost): string[] {
  const copy = worktreesCopy;
  return [
    lost.uncommitted ? copy.lostUncommitted(lost.uncommitted) : null,
    lost.unpushed ? copy.lostUnpushed(lost.unpushed) : null,
    lost.ignored_files ? copy.lostIgnored(lost.ignored_files) : null,
  ].filter((line): line is string => line !== null);
}

function WorktreeRow({
  worktree,
  request,
  now,
  enabled,
  confirming,
  onAsk,
  onCancel,
  onRemove,
}: {
  worktree: ManagedWorktree;
  request: WorktreeRequest | undefined;
  now: Date;
  enabled: boolean;
  confirming: boolean;
  onAsk: () => void;
  onCancel: () => void;
  onRemove: (force: boolean) => void;
}) {
  const copy = worktreesCopy;
  const active = parseInstant(worktree.last_activity);
  const size = worktree.size_bytes === null ? null : bytesText(worktree.size_bytes);
  const asked = request?.created_at ? parseInstant(request.created_at) : null;
  const recent = request && (!asked || now.getTime() - asked.getTime() < 10 * 60_000);
  const needsForce = recent && request.state === 'refused' && request.code === 'needs_force';
  const dirty = worktree.local !== 'clean';
  const lost: Lost =
    needsForce && request.lost
      ? request.lost
      : { uncommitted: worktree.uncommitted, unpushed: worktree.unpushed, ignored_files: worktree.ignored_files };
  const blocked = BLOCKED.includes(worktree.local);
  const failure = recent && !needsForce && request && ['failed', 'refused', 'expired'].includes(request.state) ? failureText(request) : null;
  const facts = [
    size ? (worktree.size_complete ? copy.size(size) : copy.sizeAtLeast(size)) : null,
    worktree.sessions.length > 0 ? copy.sessions(worktree.sessions.length) : null,
    active ? copy.activity(agoAge(active, now)) : null,
    dirty ? (copy.states[worktree.local] ?? copy.states.unknown) : copy.clean,
  ].filter((line): line is string => line !== null);
  const showConfirm = confirming || needsForce;
  const working = Boolean(pending(request) && recent);
  return (
    <li>
      <span className="remote-cleanup__name">{[worktree.repo, worktree.branch].filter(Boolean).join(' · ') || worktree.id}</span>
      {facts.map((line) => (
        <span className="t-footnote t-secondary" key={line}>
          {line}
        </span>
      ))}
      {failure ? (
        <span className="t-footnote assistant__problem" role="status">
          {failure}
        </span>
      ) : null}
      {working ? <span className="t-footnote t-secondary">{copy.removing}</span> : null}
      {showConfirm && !working ? (
        <div className="remote-worktrees__confirm" role="group" aria-label={copy.remove}>
          {dirty || needsForce ? (
            <>
              <p className="t-footnote">{copy.confirmLost}</p>
              <ul className="t-footnote t-secondary">
                {lostLines(lost).map((line) => (
                  <li key={line}>{line}</li>
                ))}
              </ul>
            </>
          ) : (
            <p className="t-footnote">{copy.confirmClean(size ?? '0 B')}</p>
          )}
          <div className="remote-worktrees__actions">
            <button type="button" className="button button--destructive" onClick={() => onRemove(dirty || !!needsForce)}>
              {dirty || needsForce ? copy.removeAnyway : copy.remove}
            </button>
            <button type="button" className="button" onClick={onCancel}>
              {copy.cancel}
            </button>
          </div>
        </div>
      ) : (
        <div className="remote-worktrees__actions">
          <PendingButton pending={working} expecting="seconds" disabled={!working && (!enabled || blocked)} onClick={onAsk}>
            {copy.remove}
          </PendingButton>
        </div>
      )}
    </li>
  );
}

function KeptBranches({
  data,
  enabled,
  confirming,
  onAsk,
  onCancel,
  onDelete,
}: {
  data: ManagedWorktrees;
  enabled: boolean;
  confirming: string | null;
  onAsk: (id: string) => void;
  onCancel: () => void;
  onDelete: (id: string) => void;
}) {
  const copy = worktreesCopy;
  const id = useId();
  if (data.branches.length === 0) return null;
  return (
    <div className="remote-cleanup__group">
      <p className="t-footnote remote-cleanup__label" id={id}>
        {copy.keptTitle}
      </p>
      <p className="t-footnote t-secondary">{copy.keptHint}</p>
      <ul className="remote-cleanup__list" aria-labelledby={id}>
        {data.branches.map((branch) => (
          <BranchRow
            key={branch.id}
            branch={branch}
            request={lastFor(data.requests, branch.id)}
            enabled={enabled}
            confirming={confirming === branch.id}
            onAsk={() => onAsk(branch.id)}
            onCancel={onCancel}
            onDelete={() => onDelete(branch.id)}
          />
        ))}
      </ul>
    </div>
  );
}

function BranchRow({
  branch,
  request,
  enabled,
  confirming,
  onAsk,
  onCancel,
  onDelete,
}: {
  branch: KeptBranch;
  request: WorktreeRequest | undefined;
  enabled: boolean;
  confirming: boolean;
  onAsk: () => void;
  onCancel: () => void;
  onDelete: () => void;
}) {
  const copy = worktreesCopy;
  const working = pending(request);
  const failure = request && ['failed', 'refused', 'expired'].includes(request.state) ? failureText(request) : null;
  return (
    <li>
      <span className="remote-cleanup__name">{[branch.repo, branch.branch].filter(Boolean).join(' · ')}</span>
      <span className="t-footnote t-secondary">{copy.commits(branch.commits)}</span>
      {failure ? (
        <span className="t-footnote assistant__problem" role="status">
          {failure}
        </span>
      ) : null}
      {working ? <span className="t-footnote t-secondary">{copy.deleting}</span> : null}
      {confirming && !working ? (
        <div className="remote-worktrees__confirm" role="group" aria-label={copy.deleteBranch}>
          <p className="t-footnote">{copy.confirmBranch(branch.branch)}</p>
          <div className="remote-worktrees__actions">
            <button type="button" className="button button--destructive" onClick={onDelete}>
              {copy.deleteBranch}
            </button>
            <button type="button" className="button" onClick={onCancel}>
              {copy.cancel}
            </button>
          </div>
        </div>
      ) : (
        <div className="remote-worktrees__actions">
          <PendingButton pending={working} expecting="seconds" disabled={!working && !enabled} onClick={onAsk}>
            {copy.deleteBranch}
          </PendingButton>
        </div>
      )}
    </li>
  );
}
