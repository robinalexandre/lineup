/** What Recherche and the palette share: the index, the session search, and running a result. */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useCallback, useMemo } from 'react';
import { useNavigate } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { refreshSources } from '../../api/refresh';
import { searchSessions, type SessionSearch } from '../../api/sessions';
import { offers } from '../../shared/assistant';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useLanguage } from '../../shared/i18n';
import { useScope } from '../../shared/scope';
import { useToast } from '../../shared/toast';
import { useOverview } from '../../shared/useOverview';
import { listPath } from '../sessions/links';
import { SHORTCUTS_HELP_EVENT } from '../../shell/sessionKeys';
import { copyText, useDebounced } from '../sessions/queries';
import { searchCopy } from './copy';
import { useCorpus } from './corpus';
import { buildItems, inboxItems, parsePaletteQuery, recents, type Command, type SearchItem } from './engine';

export function useSearchIndex(enabled = true): { items: SearchItem[]; inbox: SearchItem[]; loading: boolean; anyData: boolean } {
  const { corpus, loading, anyData } = useCorpus(enabled);
  const overview = useOverview().data?.data;
  const language = useLanguage();
  // The items hold words of the copy: a new language builds them again.
  const items = useMemo(() => buildItems(corpus), [corpus, language]);
  const inbox = useMemo(() => inboxItems(overview, items), [overview, items]);
  return { items, inbox, loading, anyData: anyData || overview !== undefined };
}

/** Whether a query goes to the server's full-text search (not `>` verbs nor `#412`). */
export function asksSessions(raw: string): boolean {
  const text = raw.trim();
  return offers('sessions') && text.length >= 2 && !text.startsWith('>') && !text.startsWith('#');
}

/** The one server-side group (DESIGN §8): sessions in full text, 250 ms after the last key. */
export function useSessionsGroup(raw: string, includeAutomations: boolean) {
  const { scope } = useScope();
  const settled = useDebounced(raw.trim(), 250);
  const query = parsePaletteQuery(settled);
  const text = query.repo ? '' : query.text;
  const enabled = asksSessions(settled) && text.length > 0 && scope !== 'perso';
  const result = useQuery({
    queryKey: ['search', 'sessions', text, includeAutomations],
    queryFn: ({ signal }) =>
      searchSessions(hub, text, { filter: { kind: includeAutomations ? 'all' : 'interactive' }, limit: 20, signal }),
    enabled,
    staleTime: 15_000,
    retry: false,
  });
  const typing = settled !== raw.trim();
  const data: SessionSearch | undefined = result.data;
  return {
    enabled: asksSessions(raw) && scope !== 'perso',
    loading: (enabled && result.isPending) || (typing && asksSessions(raw)),
    error: result.error,
    data: typing ? undefined : data,
    retry: () => void result.refetch(),
  };
}

export function useRunCommand(): (command: Command, options?: { itemId?: string; query?: string }) => void {
  const navigate = useNavigate();
  const { setScope } = useScope();
  const toast = useToast();
  const queryClient = useQueryClient();
  const refresh = useMutation({
    mutationFn: () => refreshSources(hub),
    onSettled: () => queryClient.invalidateQueries(),
    onSuccess: () => toast.show({ text: commonCopy.refreshed }),
    onError: (error) => {
      if (isHubError(error)) toast.show({ text: errorMessage(error) });
    },
  });
  const { mutate } = refresh;
  return useCallback(
    (command, options = {}) => {
      if (options.itemId) recents.opened(options.itemId);
      if (options.query) recents.searched(options.query);
      switch (command.kind) {
        case 'open':
          navigate(command.to, { state: command.state });
          break;
        case 'scope':
          setScope(command.scope);
          break;
        case 'refresh':
          mutate();
          break;
        case 'help':
          window.dispatchEvent(new Event(SHORTCUTS_HELP_EVENT));
          break;
        case 'sessions':
          navigate(listPath(undefined, { q: command.q }));
          break;
        case 'web':
          window.open(command.url, '_blank', 'noopener,noreferrer');
          break;
        case 'copy':
          void copyText(command.text).then((ok) => toast.show({ text: ok ? command.done : searchCopy.action.copyFailed }));
          break;
      }
    },
    [navigate, setScope, mutate, toast],
  );
}
