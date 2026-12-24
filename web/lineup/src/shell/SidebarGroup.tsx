import { useEffect, useState, type ReactNode } from 'react';
import { useLocation } from 'react-router';
import { Icon, type IconName } from '../design/Icon';
import { useSessionsNeedingYou } from '../features/sessions/needsYou';
import type { useScope } from '../shared/scope';
import { useOverview } from '../shared/useOverview';
import type { Place } from './places';

type Scope = ReturnType<typeof useScope>['scope'];

const storageKey = (id: string) => `lineup.sidebar.${id}`;

function readKept(id: string, fallback: boolean): boolean {
  try {
    const value = window.localStorage.getItem(storageKey(id));
    return value === null ? fallback : value === 'open';
  } catch {
    return fallback;
  }
}

function keep(id: string, open: boolean) {
  try {
    window.localStorage.setItem(storageKey(id), open ? 'open' : 'folded');
  } catch {
    // Private browsing: the group still folds, for this visit.
  }
}

export function usePlaceCount(scope: Scope): (place: Place) => number {
  const data = useOverview().data?.data;
  const sessions = useSessionsNeedingYou();
  // Sessions counts what its list puts first: the overview has no such number.
  return (place) => (place.id === 'sessions' ? sessions : data && place.count ? place.count(data, place.space ?? scope) : 0);
}

/** A fold remembered in this browser. It opens for the place on screen without being kept so. */
export function SidebarGroup({
  id,
  title,
  places,
  scope,
  folded = false,
  outOfScope = false,
  lead,
  icon,
  children,
}: {
  icon?: IconName;
  /** The entry that stands for the group: its row carries the fold, with no title of its own. */
  lead?: ReactNode;
  id: string;
  title: string;
  /** Every place under the title, the sub-group's included: they make its count when folded. */
  places: Place[];
  scope: Scope;
  /** Folded until the person opens it. */
  folded?: boolean;
  /** The picker shows the other space. */
  outOfScope?: boolean;
  children: ReactNode;
}) {
  const location = useLocation();
  const countOf = usePlaceCount(scope);
  const holdsActive = places.some((place) => place.matches(location.pathname, new URLSearchParams(location.search), location.state));
  const wanted = () => holdsActive || (!outOfScope && readKept(id, !folded));
  const [open, setOpen] = useState(wanted);
  useEffect(() => setOpen(wanted()), [outOfScope, holdsActive]);
  const count = open ? 0 : places.reduce((sum, place) => sum + countOf(place), 0);

  function toggle() {
    keep(id, !open);
    setOpen(!open);
  }

  const chevron = <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />;
  const counted = count > 0 ? <span className="sidebar__count">{count}</span> : null;
  return (
    <div className="sidebar__group">
      {lead ? (
        <div className="sidebar__lead">
          <ul>{lead}</ul>
          <button type="button" className="sidebar__fold" aria-label={title} title={title} aria-expanded={open} onClick={toggle}>
            {counted}
            {chevron}
          </button>
        </div>
      ) : (
        <button type="button" className="sidebar__group-title" title={title} aria-expanded={open} onClick={toggle}>
          {icon ? (
            <span className="sidebar__icon">
              <Icon name={icon} size={16} />
            </span>
          ) : null}
          <span className="t-section-header">{title}</span>
          {counted}
          {chevron}
        </button>
      )}
      <ul className={lead ? 'sidebar__children' : undefined} hidden={!open}>
        {children}
      </ul>
    </div>
  );
}
