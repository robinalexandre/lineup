/**
 * "Related" on a PR, a run and an issue (docs/hub-api.md §7.1, `related`): one tap opens an item
 * the hub lists on its page here, the other opens it on its host. An older server sends no
 * `related`: the section stays hidden, as it does when nothing is related.
 */

import { Link } from 'react-router';
import type { RelatedItem } from '../../api/dev';
import { paths } from '../../app/links';
import { hostLabel } from '../../shared/hosts';
import { DetailSection } from './components';
import { DevIcon, type DevIconName } from './DevIcon';
import { runWord, safeUrl } from './model';
import { relatedCopy } from './relatedCopy';

type Page = 'pr' | 'run' | 'issue';

const PAGES: Record<string, (id: string) => string> = {
  pr: paths.pr,
  review: paths.review,
  issue: paths.issue,
  run: paths.run,
  deployment: paths.deployment,
};

const ICONS: Record<string, DevIconName> = {
  pr: 'merge',
  review: 'merge',
  issue: 'dot',
  run: 'code',
  deployment: 'seal',
  branch: 'stacked',
};

export function relatedName(item: RelatedItem): string {
  const copy = relatedCopy;
  switch (item.kind) {
    case 'pr':
    case 'review':
      return copy.pr(item.number);
    case 'issue':
      return item.host === 'ado' ? copy.workItem(item.number) : copy.issue(item.number);
    case 'run':
      return copy.run(item.title ?? '', item.number);
    case 'deployment':
      return copy.deployment;
    case 'branch':
      return copy.branch(item.title ?? '');
    default:
      return item.title ?? '';
  }
}

/** The line under the name: its title, state and how it relates, as far as known. */
export function relatedDetail(item: RelatedItem, page: Page): string {
  const copy = relatedCopy;
  const parts: string[] = [];
  if (item.title && item.kind !== 'run' && item.kind !== 'branch') parts.push(item.title);
  if (item.kind === 'run' && item.state) parts.push(runWord(item.state));
  else if (item.kind === 'deployment' && item.title) parts.push(item.title);
  else if (item.state && copy.state[item.state]) parts.push(copy.state[item.state]!);
  if (item.relation === 'closes') parts.push(page === 'issue' ? copy.closesIt : copy.closedByThis);
  if (item.relation === 'mentions') parts.push(page === 'issue' ? copy.mentionsIt : copy.mentioned);
  return parts.join(' · ');
}

export function RelatedSection({ items, page }: { items: RelatedItem[] | undefined; page: Page }) {
  if (!items || items.length === 0) return null;
  return (
    <DetailSection title={relatedCopy.title} count={items.length}>
      <ul className="dev-rows">
        {items.map((item, index) => (
          <RelatedRow key={`${item.kind}:${item.id ?? item.url ?? index}`} item={item} page={page} />
        ))}
      </ul>
    </DetailSection>
  );
}

function RelatedRow({ item, page }: { item: RelatedItem; page: Page }) {
  const name = relatedName(item);
  const detail = relatedDetail(item, page);
  const link = safeUrl(item.url);
  const inApp = item.id !== null ? PAGES[item.kind] : undefined;
  const body = (
    <>
      <DevIcon name={ICONS[item.kind] ?? 'dot'} size={16} />
      <span className="dev-check__text">
        <span className="dev-check__name">{name}</span>
        {detail ? <span className="dev-check__state">{detail}</span> : null}
      </span>
    </>
  );
  const onHost = relatedCopy.openOn(name, hostLabel(item.host));
  return (
    <li className="dev-check" data-testid="related-item">
      {inApp && item.id !== null ? (
        <Link to={inApp(item.id)} className="dev-check__link">
          {body}
          <span className="dev-check__chevron" aria-hidden="true">
            ›
          </span>
        </Link>
      ) : link ? (
        <a href={link} target="_blank" rel="noopener noreferrer" className="dev-check__link" aria-label={onHost}>
          {body}
          <DevIcon name="external" size={14} />
        </a>
      ) : (
        <span className="dev-check__link">{body}</span>
      )}
      {inApp && link ? (
        <a href={link} target="_blank" rel="noopener noreferrer" className="button button--plain" aria-label={onHost} title={onHost}>
          <DevIcon name="external" size={14} />
        </a>
      ) : null}
    </li>
  );
}
