/**
 * Several of a PR's items in one message to its session (docs/hub-api.md §8.5, topic `batch`, the
 * native `PullRequestBatchSection`): failed checks, review comments and the conflict, ticked, then
 * "Send N to the session…" opens the usual message sheet. Nothing is sent by this list; the server
 * writes the message and only the user's tap on that sheet sends it.
 */

import { useState } from 'react';
import type { Change, PullRequest } from '../../api/dev';
import { BATCH_MAX, offersBatchSend, type BatchItem } from '../../api/sessionFeedback';
import { DetailSection } from './components';
import { devCopy } from './copy';
import { useDevCommands } from './commands';
import { isFinal } from './model';

/** The check states the server sends to a session (`hub_prs.FAILED`). */
const FAILED_CHECKS = ['failed', 'broken', 'expired'];

export interface BatchCandidate {
  key: string;
  label: string;
  quote: string | null;
  item: BatchItem;
}

/** What the PR holds that could go to its session: failed checks, comments from people, the conflict. */
export function batchCandidates(pr: PullRequest, news: Change[]): BatchCandidate[] {
  const found: BatchCandidate[] = pr.checks
    .filter((check) => FAILED_CHECKS.includes(check.state))
    .map((check) => ({
      key: `ci:${check.name}`,
      label: devCopy.batch.ci(check.name),
      quote: null,
      item: { topic: 'ci', check: check.name },
    }));
  for (const change of news) {
    if (change.kind !== 'comment' || change.bot) continue;
    found.push({
      key: `comment:${change.text}`,
      label: devCopy.batch.comment(change.author ?? devCopy.change.someone),
      quote: change.excerpt,
      item: { topic: 'comment', comment: change.text },
    });
  }
  if (pr.conflicts) {
    found.push({ key: 'conflict', label: devCopy.batch.conflict(pr.target), quote: null, item: { topic: 'conflict' } });
  }
  return found;
}

export function BatchSection({ pr, news }: { pr: PullRequest; news: Change[] }) {
  const commands = useDevCommands();
  const [picked, setPicked] = useState<ReadonlySet<string>>(new Set());
  const candidates = batchCandidates(pr, news);
  if (!offersBatchSend() || isFinal(pr.status) || candidates.length < 2) return null;

  const chosen = candidates.filter((candidate) => picked.has(candidate.key));
  const tooMany = chosen.length > BATCH_MAX;
  const toggle = (key: string) =>
    setPicked((now) => {
      const next = new Set(now);
      if (!next.delete(key)) next.add(key);
      return next;
    });

  return (
    <DetailSection title={devCopy.batch.title} count={candidates.length}>
      <p className="field__help">{devCopy.batch.hint}</p>
      <ul className="dev-rows">
        {candidates.map((candidate) => (
          <li key={candidate.key} className="dev-check">
            <label className="dev-check__link">
              <input
                type="checkbox"
                checked={picked.has(candidate.key)}
                onChange={() => toggle(candidate.key)}
                aria-label={devCopy.batch.pick(candidate.label)}
              />
              <span className="dev-check__text">
                <span className="dev-check__name">{candidate.label}</span>
                {candidate.quote ? <span className="dev-check__state">{candidate.quote}</span> : null}
              </span>
            </label>
          </li>
        ))}
      </ul>
      {tooMany ? (
        <p className="field__error" role="alert">
          {devCopy.batch.tooMany(BATCH_MAX)}
        </p>
      ) : null}
      <div className="dev-thread__actions">
        <button
          type="button"
          className="button button--primary"
          disabled={chosen.length < 2 || tooMany}
          onClick={() => commands.pr(pr).sendBatch(chosen.map((candidate) => candidate.item))}
        >
          {devCopy.batch.send(chosen.length)}
        </button>
      </div>
    </DetailSection>
  );
}
