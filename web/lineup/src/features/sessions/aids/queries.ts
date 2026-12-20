/** What the message box's menus read from the hub (docs/hub-api.md §8.26), and what they need to be offered. */

import { useQuery } from '@tanstack/react-query';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { getSavedPrompts, getSlashMenu, offersSavedPrompts, type SavedPrompts } from '../../../api/sessionAids';
import { REMOTE_KEY, remoteOffered } from '../remote/queries';

export const SAVED_KEY = [...REMOTE_KEY, 'saved-prompts'] as const;
export const slashKey = (sessionId: string) => ['sessions', 'slash', sessionId] as const;

/** Whether this hub keeps saved prompts for the message box. */
export function savedPromptsOffered(): boolean {
  return remoteOffered() && offersSavedPrompts();
}

/** Every saved prompt, or null on a hub without the route. */
export function useSavedPrompts(enabled: boolean) {
  return useQuery({
    queryKey: SAVED_KEY,
    enabled: enabled && savedPromptsOffered(),
    staleTime: 60_000,
    queryFn: async ({ signal }): Promise<SavedPrompts | null> => {
      try {
        return await getSavedPrompts(hub, signal);
      } catch (error) {
        if (isHubError(error, 'not_found')) return null;
        throw error;
      }
    },
  });
}

/** The commands and skills of a session, read on its computer when its menu opens and kept a minute. */
export function useSlashMenu(sessionId: string, enabled: boolean) {
  return useQuery({
    queryKey: slashKey(sessionId),
    enabled,
    staleTime: 60_000,
    retry: false,
    queryFn: ({ signal }) => getSlashMenu(hub, sessionId, signal),
  });
}
