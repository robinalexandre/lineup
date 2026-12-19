import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { Offered } from '../settings/FeatureGate';
import { ToolsScreen } from './ToolsScreen';

export const toolsRoutes: RouteObject[] = [
  {
    path: PAGES.tools,
    element: (
      <Offered feature="mcp_server">
        <ToolsScreen />
      </Offered>
    ),
  },
];
