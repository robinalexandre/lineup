import type { RouteObject } from 'react-router';
import { DEEP_LINKS, PAGES } from '../../app/links';
import { Offered } from '../settings/FeatureGate';
import { RaceScreen } from './race/RaceScreen';
import { RemoteSettingsScreen } from './remote/RemoteSettingsScreen';
import { SessionsScreen } from './SessionsScreen';

/** `/session/<id>?m=<index>` is `hub://session/<id>?m=<index>` (a transcript at a message). */
export const sessionsRoutes: RouteObject[] = [
  { path: PAGES.sessions, element: <SessionsScreen /> },
  { path: DEEP_LINKS.session, element: <SessionsScreen /> },
  { path: DEEP_LINKS.sessions, element: <SessionsScreen /> },
  {
    path: PAGES.sessionRights,
    element: (
      <Offered feature="sessions_remote">
        <SessionsScreen rights />
      </Offered>
    ),
  },
  {
    path: PAGES.sessionChanges,
    element: (
      <Offered feature="sessions_changes">
        <SessionsScreen changes />
      </Offered>
    ),
  },
  {
    path: PAGES.sessionFiles,
    element: (
      <Offered feature="sessions_files">
        <SessionsScreen files />
      </Offered>
    ),
  },
  {
    path: PAGES.sessionRace,
    element: (
      <Offered feature="sessions_race">
        <RaceScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.sessionsSettings,
    element: (
      <Offered feature="sessions_remote">
        <RemoteSettingsScreen />
      </Offered>
    ),
  },
];
