/**
 * The session's sub-agents above the transcript, built like `PlanStrip`: one line with how many
 * work and how many ended, opening the tree of sub-agents (each under the one that launched it)
 * with its state, latest activity and a way into its own transcript.
 */

import { useId, useState } from 'react';
import type { SessionAgent } from '../../api/sessions';
import { StatusGlyph } from '../../design/components';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { sessionsCopy } from './copy';
import { remoteCopy } from './remote/copy';
import { Glyph } from './Glyph';
import { agentsSummary, agentsSummaryLine, agentTree, agentWorkStatus, fold } from './model';

const FILTER_FROM = 9;
const MAX_INDENT = 4;

export function AgentsStrip({
  agents,
  onOpen,
  onStop,
}: {
  agents: SessionAgent[];
  onOpen: (agent: SessionAgent) => void;
  /** Present where the hub, the runner and the agent can stop one sub-agent on its own (§8.17). */
  onStop?: (agent: SessionAgent) => void | Promise<void>;
}) {
  const copy = sessionsCopy.agent;
  const [open, setOpen] = useState(false);
  const [filter, setFilter] = useState('');
  const treeId = useId();
  const [stopping, setStopping] = useState<string | null>(null);
  if (agents.length === 0) return null;
  const summary = agentsSummary(agents);
  const folded = fold(filter.trim());
  const rows = agentTree(agents);
  const shown = folded
    ? rows.filter(({ agent }) => fold(`${agent.description ?? ''} ${agent.type ?? ''} ${agent.stream}`).includes(folded))
    : rows;
  return (
    <section className="plan-strip agents-strip" aria-label={copy.list}>
      <button
        type="button"
        className="plan-strip__head"
        aria-expanded={open}
        aria-controls={treeId}
        title={open ? copy.hide : copy.show}
        onClick={() => setOpen((value) => !value)}
      >
        {summary.lead ? <StatusGlyph work={summary.lead} decorative /> : <Glyph name="branch" size={16} className="agents-strip__icon" />}
        <span className="plan-strip__title t-subheadline">{copy.list}</span>
        <span className="plan-strip__line t-footnote t-secondary">{agentsSummaryLine(summary)}</span>
        <Glyph name="chevronUp" size={13} className={open ? undefined : 'is-flipped'} />
      </button>
      {open ? (
        <div id={treeId} className="agents-strip__body">
          {agents.length >= FILTER_FROM ? (
            <input
              className="field__input agents-strip__filter"
              type="search"
              value={filter}
              onChange={(event) => setFilter(event.target.value)}
              placeholder={copy.filter}
              aria-label={copy.filter}
            />
          ) : null}
          {shown.length === 0 ? (
            <p className="agents-strip__none t-footnote t-secondary">{copy.none(filter.trim())}</p>
          ) : (
            <ul className="agents-strip__tree" data-list>
              {shown.map(({ agent, depth }) => {
                const state = agentWorkStatus(agent.state);
                const activity = typeof agent.activity === 'string' ? agent.activity.trim() : '';
                return (
                  <li
                    key={agent.stream}
                    className={onStop && state === 'working' ? 'agents-strip__row' : undefined}
                    style={{ paddingInlineStart: (folded ? 0 : Math.min(depth, MAX_INDENT)) * 18 }}
                  >
                    <button type="button" className="agent-node" data-list-row title={copy.hint} onClick={() => onOpen(agent)}>
                      <span className="agent-node__lead">
                        {state ? <StatusGlyph work={state} decorative /> : <Glyph name="branch" size={14} />}
                      </span>
                      <span className="agent-node__main">
                        <span className="agent-node__title-line">
                          {agent.type ? <span className="capsule t-mono agent-node__type">{agent.type}</span> : null}
                          <span className="agent-node__title" data-hub-content>
                            {agent.description ?? (agent.type ? copy.name : agent.stream)}
                          </span>
                          {state ? <span className="visually-hidden">{commonCopy.work[state]}</span> : null}
                        </span>
                        {activity ? (
                          <span className="agent-node__activity t-mono" data-hub-content>
                            <span className="visually-hidden">{copy.activity} : </span>
                            {activity}
                          </span>
                        ) : null}
                      </span>
                      <span className="agent-node__count t-caption t-secondary">{copy.messages(agent.messages)}</span>
                      <Glyph name="arrowRight" size={12} className="agent-node__chevron" />
                    </button>
                    {onStop && state === 'working' ? (
                      <PendingButton
                        className="button--plain agents-strip__stop"
                        pending={stopping === agent.stream}
                        expecting="seconds"
                        onClick={() => {
                          setStopping(agent.stream);
                          void Promise.resolve(onStop(agent)).finally(() => setStopping(null));
                        }}
                      >
                        {remoteCopy.queue.stop}
                      </PendingButton>
                    ) : null}
                  </li>
                );
              })}
            </ul>
          )}
        </div>
      ) : null}
    </section>
  );
}
