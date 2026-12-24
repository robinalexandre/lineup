/**
 * What waits for the user's go, as a poll: one checkbox per action with the whole line of
 * what it will do, then Accepter la sélection, Tout accepter, and Refuser: what is ticked,
 * or everything when nothing tells the actions apart
 * (docs/hub-api.md §20.5). Only these buttons approve; each action goes by its number and
 * rev, so what runs is exactly what is shown. After a hostile read nothing is ticked, and
 * approving everything asks a second click. An email to send has its own buttons instead.
 */

import { useEffect, useId, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { emailOf, isEmailItem, isProofItem, proofOf, type CardItem, type Chosen, type Decision } from '../../api/chat';
import { isHubError } from '../../api/errors';
import { Icon, type IconName } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { errorMessage } from '../../shared/copy';
import { assistantName } from '../../shared/assistant';
import { cardRead, defaultSelection, expireProofs, pendingItems, statusWord } from './chatModel';
import { chatCopy } from './copy';
import { EmailProposal } from './EmailProposal';
import { ProofProposal } from './ProofProposal';
import { useNow } from '../../shared/hooks';

const GLYPH: Record<CardItem['status'], IconName> = {
  pending: 'waiting',
  running: 'running',
  done: 'check',
  failed: 'attention',
  declined: 'close',
  expired: 'history',
  replaced: 'history',
};

export interface CardProps {
  items: CardItem[];
  /** Sends the decision; rejects with the hub's error. */
  onDecide: (decision: Decision, items: Chosen[]) => Promise<unknown>;
  /** Under the buttons: where the result goes, for another chat's actions. */
  note?: string;
  title?: string;
}

export function ProposalCard({ items: sent, onDecide, note, title }: CardProps) {
  const ticking = sent.some((item) => item.status === 'pending' && isProofItem(item));
  const now = useNow(ticking ? 1000 : 60_000);
  const items = expireProofs(sent, now);
  // An email to send and an action to prove are approved on their own (EmailProposal,
  // ProofProposal): never ticked, never in Accept all, and one this app can't draw is only ever
  // declined.
  const plain = items.filter((item) => !isEmailItem(item) && !isProofItem(item));
  const waiting = pendingItems(items).length;
  const pending = pendingItems(plain);
  const read = cardRead(plain);
  const warning = cardRead(items);
  const pendingKey = pending.map((i) => `${i.number}:${i.rev}`).join(',');
  const [selected, setSelected] = useState<Set<number>>(() => defaultSelection(plain));
  const [busy, setBusy] = useState<Decision | 'all' | null>(null);
  const [confirmAll, setConfirmAll] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const headingId = useId();
  const seen = useRef(pendingKey);

  useEffect(() => {
    if (seen.current === pendingKey) return;
    seen.current = pendingKey;
    // The list changed under the card (a 409, an expiry): keep only what still waits.
    setSelected((current) => new Set(pending.filter((i) => current.has(i.number)).map((i) => i.number)));
    setConfirmAll(false);
  }, [pendingKey, pending]);

  const chosen = useMemo(() => pending.filter((i) => selected.has(i.number)), [pending, selected]);

  async function run(decision: Decision, which: CardItem[], label: Decision | 'all') {
    if (!which.length || busy) return;
    setBusy(label);
    setProblem(null);
    try {
      await onDecide(
        decision,
        which.map((i) => ({ number: i.number, rev: i.rev })),
      );
      setConfirmAll(false);
    } catch (error) {
      if (isHubError(error, 'proposal_changed')) setProblem(chatCopy.card.changed);
      else if (isHubError(error, 'busy')) setProblem(chatCopy.card.busy(assistantName()));
      else if (isHubError(error)) setProblem(errorMessage(error));
      else setProblem(chatCopy.composer.failed);
    } finally {
      setBusy(null);
    }
  }

  const declinesSome = chosen.length > 0 && chosen.length < pending.length;

  function approveAll(clicks: number) {
    if (read === 'hostile' && !confirmAll) {
      setConfirmAll(true);
      return;
    }
    // The second half of a double-click confirms nothing.
    if (read === 'hostile' && clicks > 1) return;
    void run('approve', pending, 'all');
  }

  function onKeyDown(event: KeyboardEvent<HTMLElement>) {
    if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) {
      event.preventDefault();
      void run('approve', chosen, 'approve');
    }
  }

  const toggle = (number: number) =>
    setSelected((current) => {
      const next = new Set(current);
      if (next.has(number)) next.delete(number);
      else next.add(number);
      return next;
    });

  return (
    <section
      className={`proposal-card proposal-card--${warning}`}
      aria-labelledby={headingId}
      onKeyDown={onKeyDown}
      data-pending={waiting}
    >
      <header className="proposal-card__head">
        <span className="proposal-card__glyph" aria-hidden="true">
          <Icon name={waiting ? 'waiting' : 'check'} size={16} />
        </span>
        <h2 id={headingId} className="proposal-card__title t-headline">
          {title ?? chatCopy.card.title(waiting)}
        </h2>
      </header>
      {waiting && warning !== 'none' ? (
        <p className={`proposal-card__warning proposal-card__warning--${warning}`} role="note">
          <Icon name="warning" size={15} />
          <span>{warning === 'hostile' ? chatCopy.card.hostile : chatCopy.card.others}</span>
        </p>
      ) : null}
      <ul className="proposal-card__items">
        {items.map((item) => {
          const proof = proofOf(item);
          if (proof) {
            return (
              <li key={`${item.number}-${item.rev}`} className={`proposal-item proposal-item--proof proposal-item--${item.status}`}>
                <ProofProposal item={item} proof={proof} now={now} onDecide={onDecide} />
              </li>
            );
          }
          const email = isProofItem(item) ? null : emailOf(item);
          if (email) {
            return (
              <li key={item.number} className={`proposal-item proposal-item--email proposal-item--${item.status}`}>
                <EmailProposal item={item} email={email} onDecide={onDecide} />
              </li>
            );
          }
          if (isEmailItem(item) || isProofItem(item)) {
            const open = item.status === 'pending';
            const unshown = isProofItem(item) ? chatCopy.proof.unreadable : chatCopy.email.unshown;
            return (
              <li key={item.number} className={`proposal-item proposal-item--email proposal-item--${item.status}`}>
                <span className="proposal-item__status" aria-hidden="true">
                  <Icon name={GLYPH[item.status] ?? 'info'} size={14} />
                </span>
                <div className="proposal-item__text">
                  <span className="proposal-item__number t-caption">{item.number}</span>
                  <span className="proposal-item__summary">{item.summary}</span>
                  {open ? (
                    <>
                      <span className="proposal-item__state t-footnote">{unshown}</span>
                      <button
                        type="button"
                        className="button button--plain email-proposal__decline"
                        onClick={() => void run('decline', [item], 'decline')}
                        disabled={busy !== null}
                      >
                        {isProofItem(item) ? chatCopy.proof.decline : chatCopy.email.dontSend}
                      </button>
                    </>
                  ) : (
                    <span className="proposal-item__state t-footnote">
                      {statusWord(item.status)}
                      {item.note ? ` · ${item.note}` : ''}
                    </span>
                  )}
                </div>
              </li>
            );
          }
          const id = `${headingId}-${item.number}`;
          const open = item.status === 'pending';
          return (
            <li key={item.number} className={`proposal-item proposal-item--${item.status}`}>
              {open ? (
                <input
                  id={id}
                  type="checkbox"
                  className="proposal-item__check"
                  checked={selected.has(item.number)}
                  onChange={() => toggle(item.number)}
                  disabled={busy !== null}
                />
              ) : (
                <span className="proposal-item__status" aria-hidden="true">
                  <Icon name={GLYPH[item.status] ?? 'info'} size={14} />
                </span>
              )}
              <label htmlFor={open ? id : undefined} className="proposal-item__text">
                <span className="proposal-item__number t-caption">{item.number}</span>
                <span className="proposal-item__summary">{item.summary}</span>
                {open ? null : (
                  <span className="proposal-item__state t-footnote">
                    {statusWord(item.status)}
                    {item.note ? ` · ${item.note}` : ''}
                  </span>
                )}
              </label>
            </li>
          );
        })}
      </ul>
      {pending.length ? (
        <div className="proposal-card__actions">
          <PendingButton
            pending={busy === 'approve'}
            expecting="seconds"
            className="button--primary"
            onClick={() => void run('approve', chosen, 'approve')}
            disabled={!chosen.length || (busy !== null && busy !== 'approve')}
            aria-keyshortcuts="Control+Enter Meta+Enter"
          >
            {chatCopy.card.approveSelected(chosen.length)}
          </PendingButton>
          <PendingButton
            pending={busy === 'all'}
            expecting="seconds"
            className={confirmAll ? 'button--confirm' : undefined}
            onClick={(event) => approveAll(event.detail)}
            disabled={busy !== null && busy !== 'all'}
          >
            {confirmAll ? chatCopy.card.confirmAll : chatCopy.card.approveAll}
          </PendingButton>
          <button
            type="button"
            className="button button--plain proposal-card__decline"
            onClick={() => void run('decline', declinesSome ? chosen : pending, 'decline')}
            disabled={busy !== null}
          >
            {declinesSome ? chatCopy.card.decline : chatCopy.card.declineAll}
          </button>
        </div>
      ) : null}
      {pending.length ? <p className="proposal-card__hint t-caption">{note ?? chatCopy.card.shortcut}</p> : null}
      {problem ? (
        <p className="proposal-card__problem t-footnote" role="alert">
          {problem}
        </p>
      ) : null}
    </section>
  );
}
