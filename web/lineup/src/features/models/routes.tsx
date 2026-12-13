import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { ModelsScreen } from './ModelsScreen';

export const modelsRoutes: RouteObject[] = [{ path: PAGES.models, element: <ModelsScreen /> }];
