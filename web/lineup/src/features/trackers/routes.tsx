import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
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
];
