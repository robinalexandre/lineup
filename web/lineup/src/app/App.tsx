import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { createBrowserRouter, RouterProvider } from 'react-router';
import { isHubError } from '../api/errors';
import { SessionProvider } from '../auth/session';
import { AboutProvider } from '../shared/AboutProvider';
import { OutboxRelay } from '../shared/OutboxRelay';
import { ScopeProvider } from '../shared/scope';
import { ToastProvider } from '../shared/toast';
import { BASE_PATH } from './links';
import { appRoutes } from './routes';

export function createQueryClient(): QueryClient {
  return new QueryClient({
    defaultOptions: {
      queries: {
        // A 4xx will not get better by asking again; the network and the server may.
        retry: (count, error) =>
          count < 2 && (!isHubError(error) || ['offline', 'timeout', 'internal', 'upstream'].includes(error.code)),
        refetchOnWindowFocus: true,
      },
      mutations: { retry: false },
    },
  });
}

/** Everything a screen needs around it, for the app and for tests. */
export function AppProviders({ children, queryClient }: { children: ReactNode; queryClient: QueryClient }) {
  return (
    <QueryClientProvider client={queryClient}>
      <SessionProvider>
        <AboutProvider>
          <ScopeProvider>
            <ToastProvider>
              <OutboxRelay />
              {children}
            </ToastProvider>
          </ScopeProvider>
        </AboutProvider>
      </SessionProvider>
    </QueryClientProvider>
  );
}

export function App() {
  const [queryClient] = useState(createQueryClient);
  const [router] = useState(() => createBrowserRouter(appRoutes, { basename: BASE_PATH }));
  return (
    <AppProviders queryClient={queryClient}>
      <RouterProvider router={router} />
    </AppProviders>
  );
}
