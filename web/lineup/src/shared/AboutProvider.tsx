import { useQuery, type QueryClient } from '@tanstack/react-query';
import { Fragment, useEffect, type ReactNode } from 'react';
import { getAbout } from '../api/about';
import { isHubError } from '../api/errors';
import { hub } from '../api/hub';
import { useSession } from '../auth/session';
import { aboutStore, readAbout } from './assistant';
import { useLanguage } from './i18n';

export const ABOUT_KEY = ['about'] as const;

/** Read `/about` again now: after a feature was switched (docs/hub-api.md §2.5). */
export function refreshAbout(queryClient: QueryClient): Promise<void> {
  return queryClient.invalidateQueries({ queryKey: ABOUT_KEY });
}

/**
 * Asks the server who it is once signed in and each time the app comes back to the
 * foreground (a feature may have been turned off on another device), and draws the app
 * again when the name, the features or the language changed (copy reads them at render
 * time). A server
 * without `/about` keeps the defaults.
 */
export function AboutProvider({ children }: { children: ReactNode }) {
  const { session } = useSession();
  const about = aboutStore.use();
  useQuery({
    queryKey: ABOUT_KEY,
    enabled: session !== null,
    staleTime: 0,
    refetchOnWindowFocus: 'always',
    queryFn: async () => {
      try {
        const answer = readAbout(await getAbout(hub));
        if (answer) aboutStore.set(answer);
        return answer;
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
  const lang = useLanguage();
  useEffect(() => {
    document.documentElement.lang = lang;
  }, [lang]);
  const key = `${lang}|${about.assistant_name}|${about.assistant_face ?? ''}|${about.features?.join(',') ?? '*'}`;
  return <Fragment key={key}>{children}</Fragment>;
}
