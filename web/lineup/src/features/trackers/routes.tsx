import { Navigate, type RouteObject } from 'react-router';
import { DEEP_LINKS, PAGES, paths } from '../../app/links';
import { Offered } from '../settings/FeatureGate';
import { TrackersScreen } from './TrackersScreen';

export const trackersRoutes: RouteObject[] = [
  {
    path: PAGES.trackers,
    element: (
      <Offered feature="dev">
        <TrackersScreen />
      </Offered>
    ),
  },
  // `hub://trackers`, the link of a followed issue's push: the same screen.
  { path: DEEP_LINKS.trackers, element: <Navigate to={paths.trackers()} replace /> },
];
