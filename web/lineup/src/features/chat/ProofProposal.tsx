/**
 * An action that needs the user's proof (the door, the car, a transfer), as a card of its own
 * (docs/hub-api.md §20.5): never ticked, never in Accept all. The code lives in this
 * component's state only, and goes in the approval's request.
 */

import { useEffect, useId, useRef, useState, type FormEvent, type KeyboardEvent } from 'react';
import { askProof, type CardItem, type Chosen, type Decision, type Outcome, type Proof, type ProofQuestion } from '../../api/chat';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { Icon, type IconName } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { assistantName } from '../../shared/assistant';
import { errorMessage } from '../../shared/copy';
import { listOf } from '../../shared/i18n';
import { statusWord } from './chatModel';
import { chatCopy } from './copy';
import { paymentsCopy } from '../settings/paymentsCopy';

const BLOCKED_SECONDS = 15 * 60;

const GLYPH: Record<string, IconName> = {
  pending: 'lock',
  running: 'running',
  done: 'check',
  failed: 'attention',
  declined: 'close',
  expired: 'history',
  replaced: 'history',
};

type After = { kind: 'done'; note: string | null } | { kind: 'failed'; error: string } | { kind: 'declined' } | { kind: 'gone' };

export interface ProofProposalProps {
  item: CardItem;
  proof: Proof;
  now: Date;
  onDecide: (decision: Decision, items: Chosen[]) => Promise<unknown>;
}

function remaining(milliseconds: number, round: (minutes: number) => number = Math.ceil): string {
  const seconds = Math.max(1, Math.ceil(milliseconds / 1000));
  return seconds < 60 ? chatCopy.proof.seconds(seconds) : chatCopy.proof.minutes(round(seconds / 60));
}

function question(asked: ProofQuestion): string {
  const ways = [
    ...(asked.authenticator ? [chatCopy.proof.digits] : []),
    ...(asked.letters.length ? [chatCopy.proof.letters(listOf(asked.letters.map(String)))] : []),
  ];
  return chatCopy.proof.enter(listOf(ways, 'disjunction'));
}

export function ProofProposal({ item, proof, now, onDecide }: ProofProposalProps) {
  const [asked, setAsked] = useState<ProofQuestion | null>(null);
  const [code, setCode] = useState('');
  const [cvc, setCvc] = useState('');
  const [busy, setBusy] = useState<'ask' | 'check' | 'decline' | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [blockedUntil, setBlockedUntil] = useState<number | null>(null);
  const [after, setAfter] = useState<{ key: string; value: After } | null>(null);
  const known = after?.key === item.status ? after.value : null;
  const open = item.status === 'pending' && known === null;
  const blocked = blockedUntil !== null && blockedUntil > now.getTime();
  // A purchase: the user's code, asked like any other card's, and the card's security code.
  const paying = proof.payment ?? null;
  const fieldId = useId();
  const cvcId = useId();
  const cvcHintId = useId();
  const hintId = useId();
  const problemId = useId();
  const field = useRef<HTMLInputElement>(null);
  const ending = useRef<HTMLParagraphElement>(null);
  const alert = useRef<HTMLParagraphElement>(null);

  useEffect(() => {
    if (open) return;
    setCode('');
    setCvc('');
    setAsked(null);
    setProblem(null);
  }, [open]);
  useEffect(() => {
    if (!asked) return;
    field.current?.focus();
    field.current?.form?.scrollIntoView?.({ block: 'nearest' });
  }, [asked]);
  useEffect(() => {
    if (after) ending.current?.focus();
  }, [after]);
  useEffect(() => {
    if (blockedUntil !== null) alert.current?.focus();
  }, [blockedUntil]);

  function close() {
    setCode('');
    setCvc('');
    setAsked(null);
  }

  function refused(error: unknown) {
    if (isHubError(error, 'proof_blocked')) {
      close();
      setProblem(null);
      setBlockedUntil(Date.now() + (error.retryAfter ?? BLOCKED_SECONDS) * 1000);
    } else if (isHubError(error, 'proposal_changed')) {
      close();
      setAfter({ key: item.status, value: { kind: 'gone' } });
    } else if (isHubError(error, 'busy')) setProblem(chatCopy.card.busy(assistantName()));
    else if (isHubError(error)) setProblem(errorMessage(error));
    else setProblem(chatCopy.composer.failed);
  }

  async function ask() {
    setBusy('ask');
    try {
      setAsked(await askProof(hub, item));
    } catch (error) {
      close();
      refused(error);
    } finally {
      setBusy(null);
    }
  }

  async function approve(event: FormEvent) {
    event.preventDefault();
    const typed = code.trim();
    const security = cvc.trim();
    if (!typed || busy) return;
    if (paying && !/^\d{3,4}$/.test(security)) {
      setProblem(paymentsCopy.pay.wrong);
      return;
    }
    setCode('');
    setCvc('');
    setProblem(null);
    setBusy('check');
    try {
      const outcome = (await onDecide('approve', [{ number: item.number, rev: item.rev, proof: paying ? { cvc: security, code: typed } : { code: typed } }])) as Outcome | undefined;
      const failed = outcome?.failed?.find((entry) => entry.number === item.number);
      const done = outcome?.done?.find((entry) => entry.number === item.number);
      setAfter({
        key: item.status,
        value: failed ? { kind: 'failed', error: failed.error } : { kind: 'done', note: done?.note ?? null },
      });
      setBusy(null);
    } catch (error) {
      if (isHubError(error, 'proof_refused')) {
        setProblem(chatCopy.proof.refused);
        await ask();
      } else {
        refused(error);
        setBusy(null);
      }
    }
  }

  async function decline() {
    if (busy) return;
    close();
    setProblem(null);
    setBusy('decline');
    try {
      await onDecide('decline', [{ number: item.number, rev: item.rev }]);
      setAfter({ key: item.status, value: { kind: 'declined' } });
    } catch (error) {
      refused(error);
    } finally {
      setBusy(null);
    }
  }

  function onKeyDown(event: KeyboardEvent<HTMLElement>) {
    // The card around it approves its ticked actions on Ctrl Enter: never from here.
    if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) event.stopPropagation();
    if (event.key === 'Escape' && asked && busy === null) {
      event.stopPropagation();
      close();
      setProblem(null);
    }
  }

  const declineButton = (
    <PendingButton
      className="button--plain proof-proposal__decline"
      onClick={() => void decline()}
      pending={busy === 'decline'}
      expecting="seconds"
      disabled={busy !== null && busy !== 'decline'}
    >
      {chatCopy.proof.decline}
    </PendingButton>
  );

  return (
    <section
      className={`proof-proposal proof-proposal--${item.status}`}
      aria-label={chatCopy.proof.label(proof.action)}
      onKeyDown={onKeyDown}
    >
      <header className="proof-proposal__head">
        <span className="proposal-item__number t-caption">{item.number}</span>
        <span className="proof-proposal__title t-subheadline">
          <Icon name={proof.kind === 'transfer' || paying ? 'bank' : 'lock'} size={13} />
          {paying ? paymentsCopy.pay.title : chatCopy.proof.title}
        </span>
        {open ? (
          <span className="proof-proposal__left t-footnote" role="timer">
            {chatCopy.proof.left(remaining(Date.parse(proof.expires_at) - now.getTime()))}
          </span>
        ) : null}
      </header>
      <p className="proof-proposal__text" data-hub-content>
        {proof.text}
      </p>
      {paying ? (
        <div className="proof-proposal__payment t-footnote">
          <dl data-hub-content>
            <dt>{paymentsCopy.pay.amount}</dt>
            <dd>{`${paying.amount} ${paying.currency}`}</dd>
            <dt>{paymentsCopy.pay.shop}</dt>
            <dd>{paying.shop}</dd>
            <dt>{paymentsCopy.pay.card}</dt>
            <dd>{paying.card}</dd>
            {paying.destinations ? (
              <>
                <dt>{paymentsCopy.pay.destinations}</dt>
                <dd>{paying.destinations}</dd>
              </>
            ) : null}
          </dl>
          {paying.also_shows ? (
            <p className="proposal-card__problem" role="alert">
              {paymentsCopy.pay.alsoShows(`${paying.also_shows} ${paying.currency}`)}
            </p>
          ) : null}
          <p className="proof-proposal__question">{paying.notice || paymentsCopy.limit}</p>
        </div>
      ) : null}
      {open && asked ? (
        <form className="proof-proposal__form" onSubmit={(event) => void approve(event)} autoComplete="off">
          <label className="proof-proposal__label t-subheadline" htmlFor={fieldId}>
            {chatCopy.proof.field(proof.action)}
          </label>
          <p id={hintId} className="proof-proposal__question t-footnote">
            {question(asked)}
          </p>
          <input
            ref={field}
            id={fieldId}
            className="proof-proposal__input"
            type="text"
            value={code}
            onChange={(event) => setCode(event.target.value)}
            inputMode={asked.letters.length ? 'text' : 'numeric'}
            autoComplete={asked.authenticator ? 'one-time-code' : 'off'}
            autoCapitalize="off"
            autoCorrect="off"
            spellCheck={false}
            maxLength={64}
            readOnly={busy !== null}
            aria-describedby={problem ? `${hintId} ${problemId}` : hintId}
            aria-invalid={problem === chatCopy.proof.refused || undefined}
            {...(asked.letters.length
              ? { 'data-1p-ignore': true, 'data-lpignore': 'true', 'data-bwignore': true, 'data-form-type': 'other' }
              : {})}
          />
          {paying ? (
            <>
              <label className="proof-proposal__label t-subheadline" htmlFor={cvcId}>
                {paymentsCopy.pay.field}
              </label>
              <p id={cvcHintId} className="proof-proposal__question t-footnote">
                {paymentsCopy.pay.hint}
              </p>
              <input
                id={cvcId}
                className="proof-proposal__input"
                type="password"
                value={cvc}
                onChange={(event) => setCvc(event.target.value)}
                inputMode="numeric"
                pattern="[0-9]*"
                autoComplete="off"
                autoCapitalize="off"
                autoCorrect="off"
                spellCheck={false}
                maxLength={4}
                readOnly={busy !== null}
                aria-describedby={problem ? `${cvcHintId} ${problemId}` : cvcHintId}
                aria-invalid={problem === paymentsCopy.pay.wrong || undefined}
                data-1p-ignore
                data-lpignore="true"
                data-bwignore
                data-form-type="other"
              />
            </>
          ) : null}
          <div className="proof-proposal__actions">
            <PendingButton
              type="submit"
              pending={busy === 'check'}
              expecting="seconds"
              className="button--primary"
              disabled={!code.trim() || (paying !== null && !cvc.trim()) || (busy !== null && busy !== 'check')}
              data-hub-content
            >
              {proof.action}
            </PendingButton>
            {declineButton}
          </div>
          {busy === 'check' ? (
            <p className="proof-proposal__state t-footnote" role="status">
              {paying ? paymentsCopy.pay.sending : chatCopy.proof.checking}
            </p>
          ) : null}
        </form>
      ) : open ? (
        <div className="proof-proposal__actions">
          <PendingButton
            pending={busy === 'ask'}
            expecting="seconds"
            className="button--primary"
            onClick={() => {
              setProblem(null);
              void ask();
            }}
            disabled={blocked || (busy !== null && busy !== 'ask')}
            data-hub-content
          >
            {proof.action}
          </PendingButton>
          {declineButton}
        </div>
      ) : (
        <Ending item={item} known={known} reference={ending} />
      )}
      {open && blocked ? (
        <p ref={alert} tabIndex={-1} className="proposal-card__problem t-footnote" role="alert">
          {chatCopy.proof.blocked(remaining(blockedUntil - now.getTime(), Math.round))}
        </p>
      ) : null}
      {problem && open ? (
        <p id={problemId} className="proposal-card__problem t-footnote" role="alert">
          {problem}
        </p>
      ) : null}
    </section>
  );
}

function Ending({ item, known, reference }: { item: CardItem; known: After | null; reference: React.RefObject<HTMLParagraphElement | null> }) {
  if (known?.kind === 'gone') {
    return (
      <p ref={reference} tabIndex={-1} className="proof-proposal__state t-footnote" role="status">
        <Icon name="info" size={13} />
        {chatCopy.proof.gone}
      </p>
    );
  }
  const status = known?.kind ?? item.status;
  const note = known?.kind === 'done' ? known.note : known?.kind === 'failed' ? known.error : item.note;
  return (
    <p ref={reference} tabIndex={-1} className={`proof-proposal__state proof-proposal__state--${status} t-footnote`} role="status">
      <Icon name={GLYPH[status] ?? 'info'} size={13} />
      <span>
        {statusWord(status)}
        {note ? <span data-hub-content>{` · ${note}`}</span> : null}
        {status === 'expired' ? ` · ${chatCopy.proof.again}` : ''}
      </span>
    </p>
  );
}
