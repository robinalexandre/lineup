/**
 * What links a session to others (docs/hub-api.md §8.16): "continued from" and "continued in",
 * the continuation queued for a usage limit's reset (cancellable), and "Hand off to…". A browser
 * hands off with its live passkey check; choosing to continue stays with a trusted Apple app.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Link, useNavigate } from 'react-router';
import { cancelContinuation, getHandover, handOff, type Handover } from '../../api/handover';
import { hub } from '../../api/hub';
import type { RemoteMachine } from '../../api/sessionsRemote';
import { useToast } from '../../shared/toast';
import { handoverCopy } from './handoverCopy';
import { transcriptPath } from './links';
import { livePoll } from './queries';
import { agentName, remoteErrorText } from './remote/model';
import './handover.css';

const AGENTS = ['claude', 'codex'] as const;

function clock(iso: string): string {
  const moment = new Date(iso);
  return Number.isNaN(moment.getTime()) ? '' : moment.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

export function HandoverStrip({ sessionId, canHandOff, machine }: { sessionId: string; canHandOff: boolean; machine?: RemoteMachine }) {
  const installed = machine?.runner ? machine.agents.map((item) => item.id) : [];
  const agents: readonly string[] = installed.length > 0 ? installed : AGENTS;
  const copy = handoverCopy;
  const key = ['sessions', 'handover', sessionId] as const;
  const queryClient = useQueryClient();
  const toast = useToast();
  const navigate = useNavigate();
  const [picked, setAgent] = useState<string>(AGENTS[1]);
  const agent = agents.includes(picked) ? picked : agents[0]!;
  const query = useQuery({ queryKey: key, queryFn: ({ signal }) => getHandover(hub, sessionId, signal), refetchInterval: livePoll(), staleTime: 15_000 });
  const cancel = useMutation({
    mutationFn: () => cancelContinuation(hub, sessionId),
    onSuccess: (state: Handover) => {
      queryClient.setQueryData(key, state);
      toast.show({ text: copy.cancelled });
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const start = useMutation({
    mutationFn: () => handOff(hub, sessionId, agent),
    onSuccess: (answer) => {
      toast.show({ text: copy.handedOff });
      void queryClient.invalidateQueries({ queryKey: key });
      navigate(transcriptPath(answer.command.session_id));
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const state = query.data;
  if (!state) return null;
  const { continued_from: from, continued_in: into, continuation } = state;
  const shownContinuation = continuation && continuation.state !== 'sent' ? continuation : null;
  if (!from && into.length === 0 && !shownContinuation && !canHandOff) return null;
  return (
    <section className="handover" aria-label={copy.label}>
      {from ? (
        <p className="handover__line t-footnote">
          <span className="t-secondary">{copy.continuedFrom}</span>{' '}
          <Link to={transcriptPath(from.id)} data-hub-content>
            {from.title || copy.untitled}
          </Link>
        </p>
      ) : null}
      {into.length > 0 ? (
        <p className="handover__line t-footnote">
          <span className="t-secondary">{copy.continuedIn}</span>{' '}
          {into.map((session, index) => (
            <span key={session.id}>
              {index > 0 ? ', ' : null}
              <Link to={transcriptPath(session.id)} data-hub-content>
                {session.title || copy.untitled}
              </Link>
            </span>
          ))}
        </p>
      ) : null}
      {shownContinuation ? (
        <p className="handover__line t-footnote">
          {shownContinuation.state === 'queued' ? copy.queued(clock(shownContinuation.run_at)) : null}
          {shownContinuation.state === 'offered' ? copy.offered(clock(shownContinuation.resets_at)) : null}
          {shownContinuation.state === 'skipped' ? copy.skipped : null}
          {shownContinuation.state === 'failed' ? copy.failed : null}
          {shownContinuation.state === 'queued' || shownContinuation.state === 'offered' ? (
            <>
              {' '}
              <button type="button" className="handover__link" disabled={cancel.isPending} aria-busy={cancel.isPending || undefined} onClick={() => cancel.mutate()}>
                {cancel.isPending ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
                {copy.cancel}
              </button>
            </>
          ) : null}
        </p>
      ) : null}
      {canHandOff ? (
        <div className="handover__hand form-row">
          <label className="t-footnote">
            <span className="t-secondary">{copy.handOff}</span>{' '}
            <select value={agent} onChange={(event) => setAgent(event.target.value)} disabled={start.isPending}>
              {agents.map((id) => (
                <option key={id} value={id}>
                  {agentName(id)}
                </option>
              ))}
            </select>
          </label>
          <button type="button" className="btn" disabled={start.isPending} aria-busy={start.isPending || undefined} title={copy.handOffHint} onClick={() => start.mutate()}>
            {start.isPending ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
            {copy.handOffTo(agentName(agent))}
          </button>
        </div>
      ) : null}
    </section>
  );
}
