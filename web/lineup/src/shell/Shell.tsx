/**
 * The window (DESIGN §3.3): the sidebar, the toolbar (the place and what it is for, the scope
 * picker, New, refresh, search), the offline banner, and the screen of the current route. Below
 * 760 px the sidebar gives way to the phone's tab bar and list/detail screens show one pane.
 */

import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Link, Outlet, useLocation } from 'react-router';
import { hub } from '../api/hub';
import { refreshSources } from '../api/refresh';
import { paths } from '../app/links';
import { useSession } from '../auth/session';
import { Banner, ScopePicker } from '../design/components';
import { Icon } from '../design/Icon';
import { assistantName } from '../shared/assistant';
import { commonCopy, errorMessage } from '../shared/copy';
import { clock, parseInstant } from '../shared/format';
import { useNarrow, useOnline } from '../shared/hooks';
import { usePendingWrites } from '../shared/OutboxRelay';
import { useScope } from '../shared/scope';
import { useToast } from '../shared/toast';
import { useUsageTracking } from '../shared/usageScreens';
import { useOverview } from '../shared/useOverview';
import { isHubError } from '../api/errors';
import { FollowReposPrompt } from '../features/repos/entry';
import { PendingPromptsBadge } from '../features/sessions/remote/entry';
import { TimerAlarms } from '../features/timers/TimerAlarms';
import { CommandPalette } from './CommandPalette';
import { shellCopy } from './copy';
import { ComposeMenu } from './ComposeMenu';
import {
  ASSISTANT_PLACES,
  currentHub,
  currentPlace,
  KNOWLEDGE,
  offered,
  PERSO_PLACES,
  PLACES,
  PRO_PLACES,
  SEARCH,
  SETTINGS,
  TODAY,
  type Place,
} from './places';
import { ShortcutHelp } from './ShortcutHelp';
import { TabBar } from './TabBar';
import { useSessionShortcuts } from './useSessionShortcuts';
import { useShortcuts } from './useShortcuts';
import './shell.css';

/** The places whose content the scope changes: elsewhere the picker would do nothing. */
const SCOPED = new Set<string | undefined>([TODAY.id, SEARCH.id, KNOWLEDGE.id, 'tasks']);

const MOD = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘' : 'Ctrl';

export function Shell() {
  const { scope, setScope } = useScope();
  const { device } = useSession();
  const overview = useOverview();
  const online = useOnline();
  const narrow = useNarrow();
  const toast = useToast();
  const queryClient = useQueryClient();
  const location = useLocation();
  const [paletteOpen, setPaletteOpen] = useState(false);
  const insecure = plainHttp(window.location);

  const refresh = useMutation({
    mutationFn: () => refreshSources(hub),
    onSettled: () => queryClient.invalidateQueries(),
    onSuccess: (answer) =>
      toast.show({ text: answer.skipped?.ado === 'pc_only' ? commonCopy.refreshedAdo : commonCopy.refreshed }),
    onError: (error) => {
      if (isHubError(error)) toast.show({ text: errorMessage(error) });
    },
  });

  const { mutate } = refresh;
  const handlers = useMemo(
    () => ({ openPalette: () => setPaletteOpen(true), setScope, refresh: () => mutate() }),
    [setScope, mutate],
  );
  useShortcuts(handlers);
  const [helpOpen, setHelpOpen] = useState(false);
  const openHelp = useCallback(() => setHelpOpen(true), []);
  useSessionShortcuts(openHelp);
  useUsageTracking();

  const data = overview.data?.data;
  const dataTime = data ? clock(parseInstant(data.generated_at) ?? new Date(overview.dataUpdatedAt)) : null;
  const servedOffline = overview.data?.offline ?? false;
  const offline = !online || servedOffline || isHubError(overview.error, 'offline');
  const pendingWrites = usePendingWrites();

  const hidden = useMemo(() => {
    if (!data || scope === 'all') return {};
    return scope === 'pro' ? { perso: data.counts.perso_attention } : { pro: data.counts.pro_attention };
  }, [data, scope]);

  const syncLine = !device
    ? shellCopy.sync.unpaired
    : !dataTime
      ? shellCopy.sync.loading
      : offline
        ? shellCopy.sync.offline(dataTime)
        : overview.isError
          ? shellCopy.sync.failed(dataTime)
          : shellCopy.sync.fresh(dataTime);

  const params = new URLSearchParams(location.search);
  const place = currentPlace(location.pathname, params, location.state);
  const hubSpace = currentHub(location.pathname, params, location.state);
  // A place opened from a hub leads back to it; an open item has its own way back to its list.
  const backHub = hubSpace && place && place.to.split('?')[0] === location.pathname ? hubSpace : null;

  const closePalette = useCallback(() => setPaletteOpen(false), []);
  const proPlaces = PRO_PLACES.filter(offered);
  const persoPlaces = PERSO_PLACES.filter(offered);
  const healthPlaces = persoPlaces.filter((place) => place.group === 'health');
  const assistantPlaces = ASSISTANT_PLACES.filter(offered);
  // The same rule as the sidebar's groups: a space the hub serves nothing of has no choice.
  const spaces = useMemo(
    () => [...(proPlaces.length > 0 ? ['pro' as const] : []), ...(persoPlaces.length > 0 ? ['perso' as const] : [])],
    [proPlaces.length, persoPlaces.length],
  );
  useEffect(() => {
    if (scope !== 'all' && !spaces.includes(scope)) setScope('all');
  }, [scope, spaces, setScope]);

  return (
    <div className={`shell${narrow ? ' shell--narrow' : ''}`}>
      {narrow ? null : (
        <aside className="sidebar" aria-label={shellCopy.sidebar}>
          <div className="sidebar__brand">
            <img src={`${import.meta.env.BASE_URL}icons/favicon-32.png`} alt="" width={20} height={20} />
            <span>{shellCopy.appName}</span>
          </div>
          <nav className="sidebar__nav">
            <ul>
              <SidebarItem place={TODAY} scope={scope} />
              {offered(KNOWLEDGE) ? <SidebarItem place={KNOWLEDGE} scope={scope} /> : null}
              {offered(PLACES) ? <SidebarItem place={PLACES} scope={scope} /> : null}
            </ul>
            {assistantPlaces.length > 0 ? (
              <SidebarGroup title={assistantName()} places={assistantPlaces} scope={scope} collapsed={false} />
            ) : null}
            {proPlaces.length > 0 ? (
              <SidebarGroup title={shellCopy.groups.pro} places={proPlaces} scope={scope} collapsed={scope === 'perso'} />
            ) : null}
            {persoPlaces.length > 0 ? (
              <SidebarGroup title={shellCopy.groups.perso} places={persoPlaces} scope={scope} collapsed={scope === 'pro'}>
                {healthPlaces.length > 0 ? (
                  <li>
                    <SidebarGroup title={shellCopy.groups.health} places={healthPlaces} scope={scope} collapsed={false} />
                  </li>
                ) : null}
              </SidebarGroup>
            ) : null}
          </nav>
          <div className="sidebar__foot">
            <Link
              to={SETTINGS.to}
              className={`sidebar__item${place === SETTINGS ? ' is-active' : ''}`}
              aria-current={place === SETTINGS ? 'page' : undefined}
              title={SETTINGS.about}
            >
              <span className="sidebar__icon">
                <Icon name="settings" size={16} />
              </span>
              <span className="sidebar__label">{SETTINGS.title}</span>
              <span className="sidebar__device-name t-caption">{device?.name}</span>
            </Link>
            <p className="sidebar__sync t-caption" aria-live="polite">
              {offline ? <Icon name="offline" size={12} /> : null}
              {syncLine}
            </p>
            {pendingWrites > 0 ? <p className="sidebar__sync t-caption">{commonCopy.state.pendingWrites(pendingWrites)}</p> : null}
            {insecure ? (
              <p className="sidebar__plain-http t-caption" title={shellCopy.plainHttp.detail}>
                <Icon name="warning" size={12} />
                {shellCopy.plainHttp.badge}
              </p>
            ) : null}
          </div>
        </aside>
      )}

      <div className="shell__main">
        <header className="toolbar">
          {narrow && backHub ? (
            <Link to={paths.space(backHub)} className="button button--icon toolbar__back" aria-label={shellCopy.backTo(shellCopy.groups[backHub])}>
              <Icon name="back" size={20} />
            </Link>
          ) : null}
          <div className="toolbar__title">
            <span className="t-headline">{place?.title ?? (hubSpace ? null : shellCopy.appName)}</span>
            {place ? <span className="toolbar__about t-subheadline">{place.about}</span> : null}
          </div>
          {SCOPED.has(place?.id) ? (
            <div className="toolbar__center">
              <ScopePicker value={scope} onChange={setScope} hidden={hidden} spaces={spaces} />
            </div>
          ) : null}
          <div className="toolbar__actions">
            {narrow && place && place !== TODAY ? null : <ComposeMenu scope={narrow && hubSpace ? hubSpace : scope} compact={narrow} />}
            <button
              type="button"
              className={`button button--icon${refresh.isPending ? ' is-spinning' : ''}`}
              onClick={() => refresh.mutate()}
              disabled={refresh.isPending || !online}
              aria-label={shellCopy.refresh}
              title={`${shellCopy.refresh} (${MOD} R)`}
            >
              <Icon name="refresh" size={17} />
            </button>
            {narrow ? (
              <Link to={SETTINGS.to} className="button button--icon" aria-label={shellCopy.settings}>
                <Icon name="settings" size={20} />
              </Link>
            ) : (
              <button type="button" className="toolbar__search" onClick={() => setPaletteOpen(true)} aria-label={shellCopy.search}>
                <Icon name="search" size={15} />
                <span>{shellCopy.search}</span>
                <kbd>{`${MOD} K`}</kbd>
              </button>
            )}
          </div>
        </header>
        {narrow && insecure ? (
          <div className="shell__banners">
            <Banner tone="red" icon="warning">
              {shellCopy.plainHttp.detail}
            </Banner>
          </div>
        ) : null}
        {narrow && !offline && overview.isError && dataTime ? (
          <div className="shell__banners">
            <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => refresh.mutate() }}>
              {syncLine}
            </Banner>
          </div>
        ) : null}
        {offline ? (
          <div className="shell__banners">
            <Banner icon="offline">{dataTime ? commonCopy.banner.offline(dataTime) : commonCopy.banner.offlineShort}</Banner>
          </div>
        ) : null}
        <main className="shell__content" id="content">
          <Outlet />
        </main>
        {narrow ? <TabBar /> : null}
      </div>
      {paletteOpen ? <CommandPalette onClose={closePalette} /> : null}
      {helpOpen ? <ShortcutHelp onClose={() => setHelpOpen(false)} /> : null}
      <TimerAlarms />
      <FollowReposPrompt />
    </div>
  );
}

/** Served without HTTPS: a home server its owner chose to reach in plain HTTP on the home
 * network (docs/install.md). A development server on this computer is not one. */
export function plainHttp(location: Pick<Location, 'protocol' | 'hostname'>): boolean {
  return location.protocol === 'http:' && !['localhost', '127.0.0.1', '[::1]', '::1'].includes(location.hostname);
}

function SidebarGroup({
  title,
  places,
  scope,
  collapsed,
  children,
}: {
  title: string;
  places: Place[];
  scope: ReturnType<typeof useScope>['scope'];
  collapsed: boolean;
  /** A sub-group, shown first; its places are then left out of the list under it. */
  children?: ReactNode;
}) {
  const [open, setOpen] = useState(!collapsed);
  useEffect(() => setOpen(!collapsed), [collapsed]);
  return (
    <div className="sidebar__group">
      <button type="button" className="sidebar__group-title" aria-expanded={open} onClick={() => setOpen((v) => !v)}>
        <span className="t-section-header">{title}</span>
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />
      </button>
      <ul hidden={!open}>
        {children}
        {places
          .filter((place) => !children || !place.group)
          .map((place) => (
            <SidebarItem key={place.id} place={place} scope={scope} />
          ))}
      </ul>
    </div>
  );
}

function SidebarItem({ place, scope }: { place: Place; scope: ReturnType<typeof useScope>['scope'] }) {
  const location = useLocation();
  const overview = useOverview();
  const data = overview.data?.data;
  const count = data && place.count ? place.count(data, place.space ?? scope) : 0;
  const active = place.matches(location.pathname, new URLSearchParams(location.search), location.state);
  const link = useRef<HTMLAnchorElement>(null);
  useEffect(() => {
    if (active) link.current?.scrollIntoView?.({ block: 'nearest' });
  }, [active]);
  return (
    <li>
      <Link
        ref={link}
        to={place.to}
        className={`sidebar__item${active ? ' is-active' : ''}`}
        aria-current={active ? 'page' : undefined}
        title={place.about}
      >
        <span className="sidebar__icon" style={{ color: place.color }}>
          <Icon name={place.icon} size={16} />
        </span>
        <span className="sidebar__label">{place.title}</span>
        {count > 0 ? <span className="sidebar__count">{count}</span> : null}
        {place.id === 'sessions' ? <PendingPromptsBadge /> : null}
      </Link>
    </li>
  );
}
