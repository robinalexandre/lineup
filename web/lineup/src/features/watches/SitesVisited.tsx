/**
 * Sites visited (the watch's "…" menu, `watches_visited`): each site the runs reached, by its host
 * only, with the last visit and what came of it, even when it gave nothing; the sites the watch
 * names that no run reached yet say so.
 */

import type { VisitedSite } from '../../api/watches';
import { Dialog } from '../../design/Dialog';
import { agoAge, parseInstant } from '../../shared/format';
import { watchesCopy as copy } from './copy';
import { visitOutcome, visitVia } from './watchesModel';

export function SitesVisitedDialog({ sites, now, onClose }: { sites: VisitedSite[]; now: Date; onClose: () => void }) {
  return (
    <Dialog
      title={copy.visited.title}
      onClose={onClose}
      footer={
        <button type="button" className="button" onClick={onClose} data-autofocus>
          {copy.visited.close}
        </button>
      }
    >
      <p className="t-footnote t-secondary">{copy.visited.intro}</p>
      {sites.length === 0 ? (
        <p className="watch-empty t-secondary">{copy.visited.empty}</p>
      ) : (
        <ul className="watch-visited" aria-label={copy.visited.title}>
          {sites.map((site) => (
            <SiteRow key={site.host} site={site} now={now} />
          ))}
        </ul>
      )}
    </Dialog>
  );
}

function SiteRow({ site, now }: { site: VisitedSite; now: Date }) {
  const [last, ...earlier] = site.visits;
  const at = last ? parseInstant(last.at) : null;
  return (
    <li className="watch-visited__site" data-testid={`visited-${site.host}`}>
      <div className="watch-visited__head">
        <p className="t-headline watch-site__name">
          {site.label || site.host}
        </p>
        {site.named ? <span className="capsule watch-offer__tag">{copy.visited.named}</span> : null}
      </div>
      {site.label && site.label !== site.host ? <p className="t-footnote t-secondary">{site.host}</p> : null}
      {last ? (
        <>
          <p className={`watch-visited__outcome watch-visited--${last.outcome}`}>{visitOutcome(last)}</p>
          <p className="t-footnote t-secondary">
            {[at ? copy.visited.last(agoAge(at, now)) : null, visitVia(last)].filter(Boolean).join(' · ')}
          </p>
        </>
      ) : (
        <p className="watch-visited__outcome t-secondary">{copy.visited.notYet}</p>
      )}
      {earlier.length > 0 ? (
        <ul className="watch-visited__earlier t-footnote t-secondary" aria-label={copy.visited.earlier}>
          {earlier.map((visit, index) => {
            const when = parseInstant(visit.at);
            return <li key={`${visit.at}-${visit.source}-${index}`}>{[when ? agoAge(when, now) : null, visitOutcome(visit)].filter(Boolean).join(' · ')}</li>;
          })}
        </ul>
      ) : null}
    </li>
  );
}
