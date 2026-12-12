import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { AutomationsScreen } from './AutomationsScreen';

/** `/automations` and `/automations/<id>`: one route, so a secret shown after creating survives opening the new one. */
export const automationsRoutes: RouteObject[] = [{ path: PAGES.automations, element: <AutomationsScreen /> }];
