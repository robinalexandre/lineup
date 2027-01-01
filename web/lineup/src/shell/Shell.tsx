/**
 * The window (DESIGN §3.3): the sidebar, the toolbar (the place and what it is for, the scope
 * picker, New, refresh, search), the offline banner, and the screen of the current route. Below
 * 760 px the sidebar gives way to the phone's tab bar and list/detail screens show one pane.
 */

import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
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
import { attachedScreen, screenName, useDeclaredContext } from '../shared/screenContext';
import { useToast } from '../shared/toast';
import { useUsageTracking } from '../shared/usageScreens';
import { useOverview } from '../shared/useOverview';
import { isHubError } from '../api/errors';
import { ChatPanel } from '../features/chat/ChatPanel';
import { expressionOf } from '../features/chat/expression';
import { FloatingFace, ShowFaceButton } from '../features/chat/FloatingFace';
import { FollowReposPrompt } from '../features/repos/entry';
import { TimerAlarms } from '../features/timers/TimerAlarms';
import { CommandPalette } from './CommandPalette';
import { shellCopy } from './copy';
import { ComposeMenu } from './ComposeMenu';
import {
  ASSISTANT_PLACES,
  CHAT,
  currentHub,
  currentPlace,
  HELP,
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
import { modLabel } from './sessionKeys';
import { ShortcutHelp } from './ShortcutHelp';
import { shortcutsCopy } from './shortcutsCopy';
import { SidebarGroup, usePlaceCount } from './SidebarGroup';
import { TabBar } from './TabBar';
import { useSessionShortcuts } from './useSessionShortcuts';
import { useShortcuts } from './useShortcuts';
import './shell.css';

/** The places whose content the scope changes: elsewhere the picker would do nothing. */
const SCOPED = new Set<string | undefined>([TODAY.id, SEARCH.id, KNOWLEDGE.id, 'tasks']);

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
  // The icon rail (761 to 1000 px) opens the whole sidebar over the screen.
  const rail = useNarrow(1000) && !narrow;
  const [wide, setWide] = useState(false);
  const expanded = rail && wide;
  const expandButton = useRef<HTMLButtonElement>(null);
  const main = useRef<HTMLElement>(null);
  useEffect(() => setWide(false), [location.pathname, location.search]);
  useEffect(() => {
    if (!expanded) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return;
      event.stopPropagation();
      setWide(false);
      expandButton.current?.focus();
    };
    document.addEventListener('keydown', onKey, true);
    return () => document.removeEventListener('keydown', onKey, true);
  }, [expanded]);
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

  // Settings and Help are one detail deep on a phone: Back instead of the gear.
  const atSettings = location.pathname === paths.settings();
  const atHelp = location.pathname === paths.help();
  const before = useRef<{ to: string; state: unknown }>({ to: paths.today(), state: null });
  if (!atHelp && !location.pathname.startsWith(paths.settings())) {
    before.current = { to: location.pathname + location.search, state: location.state };
  }
  const phoneBack = atSettings
    ? { ...before.current, label: shellCopy.back }
    : atHelp
      ? { to: paths.settings(), state: null, label: shellCopy.backTo(SETTINGS.title) }
      : backHub
        ? { to: paths.space(backHub), state: null, label: shellCopy.backTo(shellCopy.groups[backHub]) }
        : null;

  const closePalette = useCallback(() => setPaletteOpen(false), []);

  // The assistant's face floats over every screen and opens the chat over it; the chat's
  // own screen keeps the face in its thread and opens no second chat.
  const atChat = location.pathname === paths.chat();
  const facing = Boolean(device) && offered(CHAT) && !atChat;
  const [chatOpen, setChatOpen] = useState(false);
  const closeChat = useCallback(() => setChatOpen(false), []);
  // A link followed from the chat shows its page: the panel does not stay over it.
  useEffect(() => setChatOpen(false), [facing, location.pathname]);
  const shown = useDeclaredContext();
  const screen = useMemo(
    () => attachedScreen(place ? screenName(place.id) : screenName(location.pathname.split('/')[1] ?? ''), place?.title ?? shellCopy.appName, shown),
    [place, location.pathname, shown],
  );
  const proPlaces = PRO_PLACES.filter(offered);
  const persoPlaces = PERSO_PLACES.filter(offered);
  const isTasks = (place: Place) => place.id === 'tasks';
  const healthPlaces = persoPlaces.filter((place) => place.group === 'health');
  // The assistant's tasks sit with its other pages here; a phone lists them in Perso.
  const chat = offered(CHAT) ? <SidebarItem place={CHAT} scope={scope} /> : null;
  const assistantPlaces = [...persoPlaces.filter(isTasks), ...ASSISTANT_PLACES.filter((place) => place !== CHAT && offered(place))];
  const sidebarPerso = persoPlaces.filter((place) => !isTasks(place));
  const items = (places: Place[]) => places.map((place) => <SidebarItem key={place.id} place={place} scope={scope} />);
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
      <a
        className="skip-link"
        href="#content"
        onClick={(event) => {
          event.preventDefault();
          main.current?.focus();
        }}
      >
        {shellCopy.skip}
      </a>
      {expanded ? <div className="sidebar-scrim" data-testid="sidebar-scrim" onClick={() => setWide(false)} /> : null}
      {narrow ? null : (
        <aside
          className={`sidebar${expanded ? ' sidebar--expanded' : ''}`}
          aria-label={shellCopy.sidebar}
          onClick={(event) => {
            if ((event.target as Element).closest('a, .sidebar__foot button')) setWide(false);
          }}
        >
          <div className="sidebar__brand">
            <img src={`${import.meta.env.BASE_URL}icons/favicon-32.png`} alt="" width={20} height={20} />
            <span>{shellCopy.appName}</span>
            {rail ? (
              <button
                type="button"
                ref={expandButton}
                className="button button--icon sidebar__expand"
                aria-label={shellCopy.expandSidebar}
                title={shellCopy.expandSidebar}
                aria-expanded={expanded}
                onClick={() => setWide(!expanded)}
              >
                <Icon name="sidebar" size={18} />
              </button>
            ) : null}
          </div>
          <nav className="sidebar__nav">
            <ul>{items([TODAY])}</ul>
            {assistantPlaces.length > 0 ? (
              <SidebarGroup id="assistant" title={assistantName()} places={assistantPlaces} scope={scope} lead={chat} folded>
                {items(assistantPlaces)}
              </SidebarGroup>
            ) : null}
            <ul>
              {assistantPlaces.length === 0 ? chat : null}
              {items([KNOWLEDGE, PLACES].filter(offered))}
            </ul>
            {proPlaces.length > 0 ? (
              <SidebarGroup id="pro" title={shellCopy.groups.pro} places={proPlaces} scope={scope} outOfScope={scope === 'perso'}>
                {items(proPlaces)}
              </SidebarGroup>
            ) : null}
            {sidebarPerso.length > 0 ? (
              <SidebarGroup id="perso" title={shellCopy.groups.perso} places={sidebarPerso} scope={scope} outOfScope={scope === 'pro'}>
                {healthPlaces.length > 0 ? (
                  <li>
                    <SidebarGroup id="health" title={shellCopy.groups.health} icon="heart" places={healthPlaces} scope={scope} folded>
                      {items(healthPlaces)}
                    </SidebarGroup>
                  </li>
                ) : null}
                {items(sidebarPerso.filter((place) => !place.group))}
              </SidebarGroup>
            ) : null}
          </nav>
          <div className="sidebar__foot">
            <Link
              to={HELP.to}
              className={`sidebar__item${place === HELP ? ' is-active' : ''}`}
              aria-current={place === HELP ? 'page' : undefined}
              title={HELP.title}
            >
              <span className="sidebar__icon">
                <Icon name="help" size={16} />
              </span>
              <span className="sidebar__label">{HELP.title}</span>
            </Link>
            <button type="button" className="sidebar__item" onClick={openHelp} title={shortcutsCopy.title}>
              <span className="sidebar__icon">
                <Icon name="command" size={16} />
              </span>
              <span className="sidebar__label">{shortcutsCopy.title}</span>
            </button>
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
          {narrow && phoneBack ? (
            <Link to={phoneBack.to} state={phoneBack.state} className="button button--icon toolbar__back" aria-label={phoneBack.label}>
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
            {device && offered(CHAT) ? <ShowFaceButton /> : null}
            {narrow ? null : <ComposeMenu scope={scope} place={place} compact={false} />}
            <button
              type="button"
              className={`button button--icon${refresh.isPending ? ' is-spinning' : ''}`}
              onClick={() => refresh.mutate()}
              disabled={refresh.isPending || !online}
              aria-busy={refresh.isPending || undefined}
              aria-label={shellCopy.refresh}
              title={`${shellCopy.refresh} (${modLabel('KeyR')})`}
            >
              <Icon name="refresh" size={17} />
            </button>
            {narrow ? (
              atSettings || atHelp ? null : (
                <Link to={SETTINGS.to} className="button button--icon" aria-label={shellCopy.settings}>
                  <Icon name="settings" size={20} />
                </Link>
              )
            ) : (
              <button type="button" className="toolbar__search" onClick={() => setPaletteOpen(true)} aria-label={shellCopy.search}>
                <Icon name="search" size={15} />
                <span>{shellCopy.search}</span>
                <kbd>{modLabel('KeyK')}</kbd>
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
        <div className="shell__stage">
          <main className="shell__content" id="content" tabIndex={-1} ref={main}>
            <Outlet />
          </main>
          {facing ? (
            <div className="shell__face-room">
              <FloatingFace activity="idle" expression={expressionOf('idle', null)} onOpen={() => setChatOpen(true)} />
            </div>
          ) : null}
        </div>
        {/* A phone: "New" floats over Today and the two hubs; elsewhere the list has its own. */}
        {narrow && (!place || place === TODAY) ? (
          <div className="compose-float">
            <ComposeMenu scope={hubSpace ?? scope} place={place} compact />
          </div>
        ) : null}
        {narrow ? <TabBar /> : null}
      </div>
      {facing && chatOpen ? <ChatPanel screen={screen} onClose={closeChat} /> : null}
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

function SidebarItem({ place, scope }: { place: Place; scope: ReturnType<typeof useScope>['scope'] }) {
  const location = useLocation();
  const count = usePlaceCount(scope)(place);
  const rail = useNarrow(1000);
  const counted = place === TODAY ? shellCopy.notOpened(count) : place.id === 'sessions' ? shellCopy.needYou(count) : undefined;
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
        // Two entries are called "Reminders": the group title tells them apart on screen only.
        aria-label={
          (place.id === 'proReminders' || place.id === 'persoReminders') && place.space
            ? [place.title, commonCopy.space[place.space], ...(count > 0 ? [count] : [])].join(', ')
            : undefined
        }
        // Collapsed to icons, the tooltip says the name.
        title={rail ? place.title : place.about}
      >
        <span className="sidebar__icon" style={{ color: place.color }}>
          <Icon name={place.icon} size={16} />
        </span>
        <span className="sidebar__label">{place.title}</span>
        {count > 0 ? (
          <span className="sidebar__count" title={counted}>
            {count}
          </span>
        ) : null}
      </Link>
    </li>
  );
}
