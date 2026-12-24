/**
 * A session in a list (DESIGN §6.7), in the grammar of `ItemRow`: its status glyph, title,
 * context (`repo@worktree · branch · machine`), the last prompt on a third line, the age, the PR
 * capsules. The capsules sit after the row's link, so a click on one opens its PR and never
 * the session.
 */

import { Link } from 'react-router';
import { offersSessionManage } from '../../api/sessions';
import { manageCopy } from './manageCopy';
import { SessionMenu } from './SessionManage';
import type { SessionSummary } from '../../api/overview';
import { StatusGlyph } from '../../design/components';
import { compactAge, parseInstant } from '../../shared/format';
import { sessionsCopy } from './copy';
import { remoteCopy } from './remote/copy';
import { agentName } from './remote/model';
import { useSessionWorkStatus } from './remote/queries';
import { Glyph } from './Glyph';
import { sessionsGrouped } from './grouping';
import { agentsLine, displayTitle, lastPromptLine, lastReplyLine, liveWaitLine, answerLine, prLabel, safeUrl, sessionContext, sessionTitle } from './model';
import { usageCopy } from './usage/copy';
import { usageLine } from './usage/model';
import { useTightestWindow } from './usage/queries';
import { workersCopy } from './workers/copy';
import './usage/usage.css';

export function SessionRow({
  session,
  to,
  now,
  selected = false,
  showsLastPrompt = true,
  grouped = false,
  nested = false,
}: {
  /** A worker right under its coordinator: its row does not name it again. */
  nested?: boolean;
  /** Under the list's computer, repo and branch headers: the context line does not repeat them. */
  grouped?: boolean;
  session: SessionSummary;
  to: string;
  now: Date;
  selected?: boolean;
  showsLastPrompt?: boolean;
}) {
  const at = parseInstant(session.last_at) ?? parseInstant(session.started_at);
  const prompt = showsLastPrompt ? lastPromptLine(session) : null;
  const reply = showsLastPrompt ? lastReplyLine(session) : null;
  const waits = liveWaitLine(session);
  const context = sessionContext(session, !grouped);
  const agents = agentsLine(session);
  const untitled = displayTitle(session) === null;
  const prs = Math.min(session.prs.length, 3);
  const status = useSessionWorkStatus(session);
  const line = usageLine(session.usage, useTightestWindow());
  // Quota, cost and changed lines belong to the grouped view; the flat list leaves them to the session's details.
  const usage = sessionsGrouped.use() ? line : null;
  return (
    <li className="row session-row">
      <Link
        to={to}
        className={`row__link${selected ? ' is-selected' : ''}`}
        data-list-row
        data-session-row
        aria-current={selected ? 'true' : undefined}
      >
        <span className="row__lead">
          <StatusGlyph work={status} />
        </span>
        {session.open ? <span className="visually-hidden">{sessionsCopy.row.openNow}</span> : null}
        <span className="row__main">
          <span className="row__title-line">
            <span className={`row__title${untitled ? ' t-secondary' : ''}`}>{sessionTitle(session)}</span>
            {session.pinned ? <Glyph name="pinned" size={12} label={manageCopy.pinnedBadge} /> : null}
            {session.archived ? <span className="capsule">{manageCopy.archivedBadge}</span> : null}
            {session.has_note ? <Glyph name="info" size={12} label={manageCopy.hasNote} /> : null}
            {/* Claude Code is the default and stays unmarked; any other agent says its name. */}
            {session.agent && session.agent !== 'claude' ? (
              <span className="capsule session-row__agent" title={remoteCopy.agent.badge(agentName(session.agent))}>
                {agentName(session.agent)}
              </span>
            ) : null}
          </span>
          {/* The PR capsules sit over the end of the first line under the title, whichever it is. */}
          <span className="session-row__lines" style={prs > 0 ? { ['--prs-room' as string]: `${prs * 46}px` } : undefined}>
            {waits ? <span className="session-row__live tone-text--pending">{waits}</span> : null}
            {waits ? <span className="session-row__live">{answerLine(session)}</span> : null}
            {context.length > 0 ? (
              <span className="session-row__context">
                {context.map((part, index) => (
                  <span key={index} className={!grouped && part.text === session.branch ? 'session-row__branch' : undefined}>
                    {index > 0 ? (
                      <span className="row__sep" aria-hidden="true">
                        ·
                      </span>
                    ) : null}
                    <span className={part.mono ? 't-mono' : undefined}>{part.text}</span>
                  </span>
                ))}
              </span>
            ) : null}
            {session.status_line || session.phase ? (
              <span className="session-row__prompt" title={manageCopy.statusLabel}>
                {[session.phase ? (manageCopy.phases[session.phase] ?? null) : null, session.status_line]
                  .filter(Boolean)
                  .join(' · ')}
              </span>
            ) : null}
            {session.done_means ? <span className="session-row__prompt">{manageCopy.doneMeans(session.done_means)}</span> : null}
            {agents ? (
              <span className="session-row__agents">
                <Glyph name="branch" size={12} />
                {agents}
              </span>
            ) : null}
            {session.worker_of && !nested ? (
              <span className="session-row__agents">
                <Glyph name="branch" size={12} />
                {workersCopy.workerOf(session.worker_of.title || workersCopy.untitled)}
              </span>
            ) : null}
            {prompt ? <span className="session-row__prompt">{prompt}</span> : null}
            {reply ? (
              <span className="session-row__prompt">
                <span className="visually-hidden">{sessionsCopy.row.lastReply} : </span>
                <span aria-hidden="true">↳ </span>
                {reply}
              </span>
            ) : null}
          </span>
          {usage ? (
            <span className="session-row__usage">
              {usage.quota.map((share) => (
                <span key={share} className="session-row__quota" title={usageCopy.quotaTitle}>
                  {share}
                </span>
              ))}
              {usage.cost ? (
                <span className="session-row__cost" title={usageCopy.costTitle}>
                  {usage.cost}
                </span>
              ) : null}
              {usage.lines ? (
                <span title={usageCopy.linesTitle(session.usage?.lines_added ?? 0, session.usage?.lines_removed ?? 0)}>{usage.lines}</span>
              ) : null}
            </span>
          ) : null}
        </span>
        <span className="row__meta">{at ? <span className="row__trailing t-caption">{compactAge(at, now)}</span> : null}</span>
      </Link>
      {offersSessionManage() ? (
        <span className="session-row__manage">
          <SessionMenu session={session} />
        </span>
      ) : null}
      {session.prs.length > 0 ? (
        <span className="row__accessory session-row__prs">
          {session.prs.slice(0, 3).map((pr) => {
            const url = safeUrl(pr.url);
            const label = prLabel(pr);
            return url ? (
              <a
                key={`${pr.repo}#${pr.number}`}
                className="capsule capsule--tint t-mono"
                href={url}
                target="_blank"
                rel="noopener noreferrer"
                aria-label={sessionsCopy.row.openPr(label)}
                title={`${pr.repo} ${label}`}
              >
                {label}
              </a>
            ) : (
              <span key={`${pr.repo}#${pr.number}`} className="capsule t-mono" title={pr.repo}>
                {label}
              </span>
            );
          })}
        </span>
      ) : null}
    </li>
  );
}
