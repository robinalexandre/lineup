import { Navigate, type RouteObject } from 'react-router';
import { DEEP_LINKS, PAGES, paths } from '../../app/links';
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
  // `hub://tools`, the link of the push when a tool asks to send something: the same screen.
  { path: DEEP_LINKS.tools, element: <Navigate to={paths.tools()} replace /> },
];
