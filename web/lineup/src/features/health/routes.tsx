import { Navigate, type RouteObject } from 'react-router';
import { DEEP_LINKS, PAGES, paths } from '../../app/links';
import { HealthProfileScreen } from './HealthProfileScreen';

/** `/health/profile` is My profile; `hub://health-profile` lands there. */
export const healthRoutes: RouteObject[] = [
  { path: PAGES.healthProfile, element: <HealthProfileScreen /> },
  { path: DEEP_LINKS['health-profile'], element: <Navigate to={paths.healthProfile()} replace /> },
];
