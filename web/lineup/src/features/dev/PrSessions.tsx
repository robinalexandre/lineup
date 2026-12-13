/**
 * The sessions working on a PR, and "Lier une session" (docs/hub-api.md §8.8): each session row has
 * "Délier", and a sheet picks one among the recent sessions to link, those of the PR's repository
 * first. The change shows at once and is put back, with its toast, when the hub refuses (DESIGN §4.5).
 */

import { useId, useMemo, useState } from 'react';
import { Link } from 'react-router';
import type { PullRequest, SessionLink } from '../../api/dev';
import { offersManualPrLinks } from '../../api/sessions';
import { paths } from '../../app/links';
import { Dialog } from '../../design/Dialog';
import { offers } from '../../shared/assistant';
import { SkeletonRow } from '../../design/components';
import { useSessionsList } from '../sessions/queries';
import { usePrSessionLinks } from '../sessions/prLinks';
import { prLinksCopy } from '../sessions/prLinksCopy';
import '../sessions/prLinks.css';
import { DetailSection } from './components';

/** Whether this server can link a session by hand and shows the sessions at all. */
export function offersSessionLinks(): boolean {
  return offersManualPrLinks() && offers('sessions');
}

function titleOf(session: { title: string | null }): string {
  return session.title?.trim() || prLinksCopy.session.untitled;
}

export function PrSessionsSection({ pr }: { pr: PullRequest }) {
  const copy = prLinksCopy.session;
  const links = usePrSessionLinks(pr);
  const [linking, setLinking] = useState(false);
  const sessions = pr.sessions ?? [];
  return (
    <>
      <DetailSection
        title={copy.title}
        count={sessions.length > 0 ? sessions.length : undefined}
        accessory={
          <button type="button" className="button button--plain" onClick={() => setLinking(true)}>
            {copy.link}
          </button>
        }
      >
        {sessions.length === 0 ? (
          <p className="dev-card__empty">{copy.none}</p>
        ) : (
          <ul className="dev-rows">
            {sessions.map((session) => (
              <li key={session.id} className="pr-links__row">
                <span className="pr-links__text">
                  <Link to={paths.session(session.id)} className="pr-links__name">
                    {titleOf(session)}
                  </Link>
                  <span className="pr-links__meta">{[session.machine, session.branch].filter(Boolean).join(' · ')}</span>
                </span>
                <button
                  type="button"
                  className="button button--plain"
                  onClick={() => void links.unlink(session, titleOf(session))}
                  aria-label={copy.unlinkSession(titleOf(session))}
                >
                  {copy.unlink}
                </button>
              </li>
            ))}
          </ul>
        )}
      </DetailSection>
      {linking ? <LinkSessionDialog pr={pr} linked={sessions} onClose={() => setLinking(false)} /> : null}
    </>
  );
}

function LinkSessionDialog({ pr, linked, onClose }: { pr: PullRequest; linked: SessionLink[]; onClose: () => void }) {
  const copy = prLinksCopy.session;
  const links = usePrSessionLinks(pr);
  const list = useSessionsList({ kind: 'interactive' });
  const [filter, setFilter] = useState('');
  const filterId = useId();
  const folder = pr.repo.toLowerCase();

  const offered = useMemo(() => {
    const taken = new Set(linked.map((session) => session.id));
    const all = (list.data?.pages ?? []).flatMap((page) => page.data.sessions).filter((session) => !taken.has(session.id));
    const here = (repo: string | null) => repo !== null && repo.toLowerCase() === folder;
    return [...all].sort((a, b) => Number(here(b.repo)) - Number(here(a.repo)));
  }, [list.data, linked, folder]);
  const needle = filter.trim().toLowerCase();
  const matching = needle
    ? offered.filter((session) => `${session.title ?? ''} ${session.repo ?? ''} ${session.branch ?? ''} ${session.machine}`.toLowerCase().includes(needle))
    : offered;

  return (
    <Dialog
      title={copy.linkTitle}
      onClose={onClose}
      footer={
        <button type="button" className="button button--primary" onClick={onClose} data-autofocus>
          {prLinksCopy.close}
        </button>
      }
    >
      <div className="pr-links">
        <div className="field">
          <label className="field__label" htmlFor={filterId}>
            {copy.filter}
          </label>
          <input id={filterId} className="field__input" type="search" value={filter} onChange={(event) => setFilter(event.target.value)} />
        </div>
        {list.isPending ? (
          <ul className="pr-links__list" aria-busy="true">
            {[1, 2, 3].map((seed) => (
              <SkeletonRow key={seed} seed={seed} />
            ))}
          </ul>
        ) : offered.length === 0 ? (
          <p className="pr-links__empty">{copy.noSuggestions}</p>
        ) : matching.length === 0 ? (
          <p className="pr-links__empty">{copy.noMatch}</p>
        ) : (
          <ul className="pr-links__list pr-links__scroll">
            {matching.map((session) => (
              <li key={session.id} className="pr-links__row">
                <span className="pr-links__text">
                  <span className="pr-links__name">{titleOf(session)}</span>
                  <span className="pr-links__meta">{[session.repo, session.branch, session.machine].filter(Boolean).join(' · ')}</span>
                </span>
                <button
                  type="button"
                  className="button"
                  onClick={() => void links.link(session, titleOf(session))}
                  aria-label={copy.linkSession(titleOf(session))}
                >
                  {prLinksCopy.pick}
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>
    </Dialog>
  );
}
