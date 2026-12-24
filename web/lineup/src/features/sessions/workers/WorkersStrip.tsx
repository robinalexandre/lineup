/**
 * The worker dock above a session's transcript (docs/hub-api.md §8.24): the session that started
 * this one, then the workers it started, each with its state, its report and a way to stop it.
 * A report is another agent's text: shown as it is, never as markup.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { Link } from 'react-router';
import { hub } from '../../../api/hub';
import { getWorkers, stopWorkers, type SessionWorker, type WorkersDock } from '../../../api/sessionWorkers';
import { StatusGlyph } from '../../../design/components';
import { PendingButton } from '../../../design/PendingButton';
import { useToast } from '../../../shared/toast';
import { Glyph } from '../Glyph';
import { transcriptPath } from '../links';
import { mostUrgent } from '../model';
import { livePoll } from '../queries';
import { agentName, remoteErrorText } from '../remote/model';
import { workersCopy as copy } from './copy';
import { isAtWork, workerLine, workerStatus } from './model';
import './workers.css';

export function WorkersStrip({ sessionId }: { sessionId: string }) {
  const key = ['sessions', 'workers', sessionId] as const;
  const queryClient = useQueryClient();
  const toast = useToast();
  const [open, setOpen] = useState(false);
  const listId = useId();
  const query = useQuery({ queryKey: key, queryFn: ({ signal }) => getWorkers(hub, sessionId, signal), refetchInterval: livePoll(), staleTime: 15_000, retry: false });
  const stop = useMutation({
    mutationFn: (worker: string | undefined) => stopWorkers(hub, sessionId, worker),
    onSuccess: (dock: WorkersDock, worker) => {
      queryClient.setQueryData(key, dock);
      toast.show({ text: worker ? copy.stopped : copy.stoppedAll });
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const dock = query.data;
  if (!dock || (!dock.coordinator && dock.workers.length === 0)) return null;
  return (
    <>
      {dock.coordinator ? (
        <p className="workers-from t-footnote">
          <span className="t-secondary">{copy.startedBy}</span>{' '}
          <Link to={transcriptPath(dock.coordinator.id)} data-hub-content>
            {dock.coordinator.title || copy.untitled}
          </Link>
        </p>
      ) : null}
      {dock.workers.length > 0 ? (
        <section className="plan-strip workers-strip" aria-label={copy.title}>
          <button
            type="button"
            className="plan-strip__head"
            aria-expanded={open}
            aria-controls={listId}
            title={open ? copy.hide : copy.show}
            onClick={() => setOpen((value) => !value)}
          >
            <StatusGlyph work={mostUrgent(dock.workers.map(workerStatus))} decorative />
            <span className="plan-strip__title t-subheadline">{copy.title}</span>
            <span className="plan-strip__line t-footnote t-secondary">{copy.summary(dock.running, dock.total)}</span>
            <Glyph name="chevronUp" size={13} className={open ? undefined : 'is-flipped'} />
          </button>
          {open ? (
            <div id={listId} className="workers-strip__body">
              <ul className="workers-strip__list">
                {dock.workers.map((worker) => (
                  <WorkerRow key={worker.id} worker={worker} busy={stop.isPending} stopping={stop.isPending && stop.variables === worker.id} onStop={() => stop.mutate(worker.id)} />
                ))}
              </ul>
              {dock.workers.filter(isAtWork).length > 1 ? (
                <PendingButton className="button--plain" pending={stop.isPending && stop.variables === undefined} expecting="seconds" disabled={stop.isPending && stop.variables !== undefined} onClick={() => stop.mutate(undefined)}>
                  {copy.stopAll}
                </PendingButton>
              ) : null}
            </div>
          ) : null}
        </section>
      ) : null}
    </>
  );
}

function WorkerRow({ worker, busy, stopping, onStop }: { worker: SessionWorker; busy: boolean; stopping: boolean; onStop: () => void }) {
  const title = worker.title || copy.untitled;
  return (
    <li className="worker-row">
      <StatusGlyph work={workerStatus(worker)} decorative />
      <div className="worker-row__main">
        <span className="worker-row__title" data-hub-content>
          {worker.there ? <Link to={transcriptPath(worker.id)}>{title}</Link> : title}
        </span>
        <span className="t-footnote t-secondary">
          {workerLine(worker)}
          {worker.agent && worker.agent !== 'claude' ? ` · ${agentName(worker.agent)}` : null}
          {worker.branch ? (
            <>
              {' · '}
              <span className="t-mono" data-hub-content>
                {worker.branch}
              </span>
            </>
          ) : null}
          {worker.there ? null : ` · ${copy.gone}`}
        </span>
        {worker.report ? (
          <details className="worker-row__report t-footnote">
            <summary>{worker.outcome === 'ask' ? copy.question : copy.report}</summary>
            <p data-hub-content>{worker.report}</p>
          </details>
        ) : null}
      </div>
      {isAtWork(worker) ? (
        <PendingButton className="button--plain" pending={stopping} expecting="seconds" disabled={busy && !stopping} aria-label={copy.stopOne(title)} onClick={onStop}>
          {copy.stop}
        </PendingButton>
      ) : null}
    </li>
  );
}
