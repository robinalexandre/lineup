/**
 * The tracker's one hook into the app (docs/hub-api.md §35): the router's location as a kind
 * of screen, never the item opened. The names match the native app's, so the summary reads
 * the same across the user's devices.
 */

import { useEffect } from 'react';
import { useLocation } from 'react-router';
import { hub } from '../api/hub';
import { postUsage } from '../api/usage';
import { useSession } from '../auth/session';
import { flushUsage, setUsageSender, trackScreen } from './usage';

/** First segment of the path (below the base) to the screen's kind. */
const SCREENS: Record<string, string> = {
  today: 'today',
  timers: 'timers',
  meals: 'meals',
  workout: 'workout',
  pr: 'pull_requests',
  review: 'reviews',
  run: 'pipelines',
  deployment: 'deployments',
  issue: 'issues',
  reminder: 'reminders',
  handoff: 'handoffs',
  session: 'sessions',
  sessions: 'sessions',
  automations: 'automations',
  sport: 'sport',
  projects: 'projects',
  project: 'projects',
  recipes: 'recipes',
  guides: 'guides',
  guide: 'guides',
  log: 'sport',
  tasks: 'tasks',
  note: 'knowledge',
  search: 'search',
  chat: 'chat',
  assistant: 'assistant',
  portrait: 'portrait',
  dreams: 'dreams',
  places: 'places',
  mails: 'mails',
  watches: 'watches',
  watch: 'watches',
  repos: 'followed_repos',
  activity: 'activity',
  health: 'health_profile',
};

/** Réglages' own pages, by their second segment. */
const SETTINGS: Record<string, string> = {
  followups: 'settings.followups',
  sentinel: 'settings.sentinel',
  approvals: 'settings.approvals',
  'mail-send': 'settings.mail_send',
  accounts: 'settings.accounts',
  features: 'settings.features',
  sessions: 'settings.sessions',
  repos: 'followed_repos',
  usage: 'settings.usage',
};

/**
 * The kind of screen a path (relative to the router's base, `/reminder/abc`) shows, or null
 * for one that is not worth a count (pairing, the sign-in callback, a path nobody listed).
 */
export function screenOf(pathname: string): string | null {
  const [first = '', second = ''] = pathname.split('/').filter(Boolean);
  if (first === 'settings') return second ? (SETTINGS[second] ?? null) : 'settings';
  return SCREENS[first] ?? null;
}

/**
 * Mounted once in the shell: tells the tracker how to post, counts each screen as the route
 * changes and sends what waits when the page is hidden.
 */
export function useUsageTracking(): void {
  const { pathname } = useLocation();
  const { session } = useSession();
  const signedIn = session !== null;

  useEffect(() => {
    if (!signedIn) return undefined;
    setUsageSender((events, options) => postUsage(hub, events, options));
    const hide = () => {
      if (document.visibilityState === 'hidden') void flushUsage({ keepalive: true });
    };
    const leave = () => void flushUsage({ keepalive: true });
    document.addEventListener('visibilitychange', hide);
    window.addEventListener('pagehide', leave);
    return () => {
      document.removeEventListener('visibilitychange', hide);
      window.removeEventListener('pagehide', leave);
      setUsageSender(null);
    };
  }, [signedIn]);

  useEffect(() => {
    const screen = screenOf(pathname);
    if (screen !== null) trackScreen(screen);
  }, [pathname, signedIn]);
}
