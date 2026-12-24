import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { HelpScreen } from './HelpScreen';

export const helpRoutes: RouteObject[] = [{ path: PAGES.help, element: <HelpScreen /> }];
