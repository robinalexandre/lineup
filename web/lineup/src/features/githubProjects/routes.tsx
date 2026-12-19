import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { Offered } from '../settings/FeatureGate';
import { ProjectScreen } from './ProjectScreen';
import { ProjectsScreen } from './ProjectsScreen';

export const githubProjectsRoutes: RouteObject[] = [
  {
    path: PAGES.githubProjects,
    element: (
      <Offered feature="dev">
        <ProjectsScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.githubProject,
    element: (
      <Offered feature="dev">
        <ProjectScreen />
      </Offered>
    ),
  },
];
