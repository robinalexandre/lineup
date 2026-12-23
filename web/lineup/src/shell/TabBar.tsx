/** The phone's way around: the native app's tabs (DESIGN §3.1), always in sight at the bottom. */

import { Link, useLocation } from 'react-router';
import type { Space } from '../api/types';
import { paths } from '../app/links';
import { Icon, type IconName } from '../design/Icon';
import { assistantName } from '../shared/assistant';
import { useScope } from '../shared/scope';
import { useOverview } from '../shared/useOverview';
import { shellCopy } from './copy';
import { CHAT, currentHub, currentPlace, hubPlaces, offered, SEARCH, TODAY, type Place } from './places';

interface Tab {
  id: string;
  to: string;
  title: string;
  icon: IconName;
  active: boolean;
  count?: number;
}

export function TabBar() {
  const { pathname, search, state } = useLocation();
  const { scope } = useScope();
  const data = useOverview().data?.data;
  const params = new URLSearchParams(search);
  const place = currentPlace(pathname, params, state);
  const hub = currentHub(pathname, params, state);

  const hubTab = (space: Space, icon: IconName): Tab[] =>
    hubPlaces(space).length > 0
      ? [{ id: space, to: paths.space(space), title: shellCopy.groups[space], icon, active: hub === space }]
      : [];

  const placeTab = (of: Place, title = of.title, count = 0): Tab => ({ id: of.id, to: of.to, title, icon: of.icon, active: place === of, count });

  const tabs = [
    placeTab(TODAY, TODAY.title, data ? TODAY.count?.(data, scope) : 0),
    ...(offered(CHAT) ? [placeTab(CHAT, assistantName())] : []),
    ...hubTab('pro', 'terminal'),
    ...hubTab('perso', 'house'),
    placeTab(SEARCH),
  ];

  return (
    <nav className="tab-bar" aria-label={shellCopy.tabs}>
      {tabs.map((tab) => (
        <Link
          key={tab.id}
          to={tab.to}
          className={`tab-bar__item${tab.active ? ' is-active' : ''}`}
          aria-current={tab.active ? 'page' : undefined}
        >
          <span className="tab-bar__icon">
            <Icon name={tab.icon} size={24} />
            {tab.count ? <span className="tab-bar__badge">{tab.count}</span> : null}
          </span>
          <span className="tab-bar__title">{tab.title}</span>
        </Link>
      ))}
    </nav>
  );
}
