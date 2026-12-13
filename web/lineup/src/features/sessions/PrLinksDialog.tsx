/**
 * "Lier une PR" (docs/hub-api.md §8.8): the PRs a session shows, each with "Délier" (the ones the
 * transcript or a branch found included), and a way to add one: pick among the PRs the app already
 * lists, or type a repository and a number. Each change shows at once and is put back, with its
 * toast, when the hub refuses (DESIGN §4.5); a typed form that is wrong says so under its field.
 */

import { useQuery } from '@tanstack/react-query';
import { useId, useMemo, useState, type FormEvent } from 'react';
import { devQuery } from '../../api/dev';
import { hub } from '../../api/hub';
import type { SessionPR, SessionSummary } from '../../api/overview';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { offers } from '../../shared/assistant';
import { prLabel, safeUrl } from './model';
import { candidates, guessRepo, typedNumber, useSessionPrLinks, validRepo, type KnownPr } from './prLinks';
import { prLinksCopy } from './prLinksCopy';
import './prLinks.css';

const SHOWN = 8;

export function PrLinksDialog({ session, onClose }: { session: SessionSummary; onClose: () => void }) {
  const copy = prLinksCopy;
  const links = useSessionPrLinks(session.id);
  const dev = useQuery({ ...devQuery(hub), enabled: offers('dev') });
  const [filter, setFilter] = useState('');
  const [repo, setRepo] = useState(() => guessRepo(session));
  const [number, setNumber] = useState('');
  const [problem, setProblem] = useState<{ repo?: string; number?: string }>({});
  const repoId = useId();
  const numberId = useId();
  const filterId = useId();

  const offered = useMemo(() => candidates(session, dev.data?.data), [session, dev.data]);
  const needle = filter.trim().toLowerCase();
  const matching = needle
    ? offered.filter((pr) => `${pr.repo} #${pr.number} ${pr.title}`.toLowerCase().includes(needle))
    : offered;

  const submit = (event: FormEvent) => {
    event.preventDefault();
    const found = typedNumber(number);
    const next = {
      repo: validRepo(repo) ? undefined : copy.repoInvalid,
      number: found !== null ? undefined : copy.numberInvalid,
    };
    setProblem(next);
    if (next.repo || next.number || found === null) return;
    setNumber('');
    void links.linkTyped(repo.trim(), found);
  };

  return (
    <Dialog
      title={copy.title}
      onClose={onClose}
      footer={
        <button type="button" className="button button--primary" onClick={onClose} data-autofocus>
          {copy.close}
        </button>
      }
    >
      <div className="pr-links">
        <section aria-label={copy.linked}>
          <h3 className="t-section-header">{copy.linked}</h3>
          {session.prs.length === 0 ? (
            <p className="pr-links__empty">{copy.none}</p>
          ) : (
            <ul className="pr-links__list">
              {session.prs.map((pr) => (
                <LinkedRow key={`${pr.repo}#${pr.number}`} pr={pr} onUnlink={() => void links.unlink(pr)} />
              ))}
            </ul>
          )}
        </section>

        <section aria-label={copy.suggestions}>
          <h3 className="t-section-header">{copy.suggestions}</h3>
          {offered.length > SHOWN ? (
            <div className="field">
              <label className="field__label" htmlFor={filterId}>
                {copy.filter}
              </label>
              <input id={filterId} className="field__input" type="search" value={filter} onChange={(event) => setFilter(event.target.value)} />
            </div>
          ) : null}
          {offered.length === 0 ? (
            <p className="pr-links__empty">{copy.noSuggestions}</p>
          ) : matching.length === 0 ? (
            <p className="pr-links__empty">{copy.noMatch}</p>
          ) : (
            <ul className="pr-links__list pr-links__scroll">
              {matching.slice(0, needle ? matching.length : SHOWN * 4).map((pr) => (
                <OfferedRow key={pr.id} pr={pr} onLink={() => void links.link(pr)} />
              ))}
            </ul>
          )}
        </section>

        <form onSubmit={submit} noValidate aria-label={copy.typed}>
          <h3 className="t-section-header">{copy.typed}</h3>
          <div className="pr-links__typed">
            <div className="field">
              <label className="field__label" htmlFor={repoId}>
                {copy.repo}
              </label>
              <input
                id={repoId}
                className="field__input t-mono"
                value={repo}
                placeholder={copy.repoHint}
                autoCapitalize="none"
                autoCorrect="off"
                spellCheck={false}
                aria-invalid={problem.repo ? true : undefined}
                onChange={(event) => {
                  setRepo(event.target.value);
                  setProblem((now) => ({ ...now, repo: undefined }));
                }}
              />
            </div>
            <div className="field">
              <label className="field__label" htmlFor={numberId}>
                {copy.number}
              </label>
              <input
                id={numberId}
                className="field__input t-mono"
                inputMode="numeric"
                value={number}
                aria-invalid={problem.number ? true : undefined}
                onChange={(event) => {
                  setNumber(event.target.value);
                  setProblem((now) => ({ ...now, number: undefined }));
                }}
              />
            </div>
            <button type="submit" className="button">
              {copy.link}
            </button>
          </div>
          <FieldProblem text={problem.repo ?? problem.number} />
          <p className="field__help">{copy.notFollowed}</p>
        </form>
      </div>
    </Dialog>
  );
}

function LinkedRow({ pr, onUnlink }: { pr: SessionPR; onUnlink: () => void }) {
  const label = prLabel(pr);
  const url = safeUrl(pr.url);
  const name = (
    <span className="pr-links__name">
      <span className="t-mono">{label}</span>
      {pr.title ? ` ${pr.title}` : ''}
    </span>
  );
  return (
    <li className="pr-links__row">
      <span className="pr-links__text">
        {url ? (
          <a href={url} target="_blank" rel="noopener noreferrer" className="pr-links__name">
            {name}
          </a>
        ) : (
          name
        )}
        <span className="pr-links__meta">
          {pr.repo}
          {pr.manual ? ` · ${prLinksCopy.manual}` : ''}
        </span>
      </span>
      <button type="button" className="button button--plain" onClick={onUnlink} aria-label={prLinksCopy.unlinkPr(label)}>
        {prLinksCopy.unlink}
      </button>
    </li>
  );
}

function OfferedRow({ pr, onLink }: { pr: KnownPr; onLink: () => void }) {
  const label = prLabel(pr);
  return (
    <li className="pr-links__row">
      <span className="pr-links__text">
        <span className="pr-links__name">
          <span className="t-mono">{label}</span> {pr.title}
        </span>
        <span className="pr-links__meta">{pr.repo}</span>
      </span>
      <button type="button" className="button" onClick={onLink} aria-label={prLinksCopy.linkPr(label)}>
        {prLinksCopy.pick}
      </button>
    </li>
  );
}
