/**
 * « Marquer comme lu » on a row of « Nouveautés » and « Tout marquer lu » on its header (the
 * native `TodayActions`, DESIGN §4.4): the rows leave at once behind the « Annuler » toast, then
 * the write goes: a PR's or an issue's read, a run's ack, or one `POST /dev/news/read` for the
 * rows the section listed. A failed write brings its rows back with the error toast.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useCallback, useMemo } from 'react';
import { acknowledgeBuild, DEV_KEY, markIssueRead, markNewsRead, markPullRequestRead, newsReadBatches } from '../../api/dev';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { markSeen } from '../../api/needsYou';
import type { AttentionItem } from '../../api/overview';
import { offers } from '../../shared/assistant';
import { commonCopy } from '../../shared/copy';
import { useStaging } from '../../shared/staging';
import { useToast } from '../../shared/toast';
import { failureMessage } from '../dev/useDev';
import { todayCopy } from './copy';

/** A row of « Nouveautés » that is read here: a PR, an issue or a run. A handoff's run keeps « Terminer ». */
export function readsAsNews(item: AttentionItem): boolean {
  return item.kind === 'pr' || item.kind === 'issue' || item.kind === 'build';
}

export const rowKey = (item: AttentionItem) => `${item.kind}:${item.id}`;

export interface NewsReads {
  /** The rows taken away, by `kind:id`, until the overview read after their write answers. */
  hidden: ReadonlySet<string>;
  markRead: (item: AttentionItem) => void;
  /** « Marquer comme traité » on a row of À traiter, whatever its kind; absent without `needs_you_handled`. */
  markHandled?: (item: AttentionItem) => void;
  /** Only the rows given, so what arrived after the section was drawn stays unread. */
  markAllRead: (items: AttentionItem[]) => void;
  undoLast: () => boolean;
}

const ALL = 'news:all';
const HANDLED = 'handled:';

function sendOne(item: AttentionItem, handled: boolean): Promise<unknown> {
  if (handled) return markSeen(hub, [item], true);
  switch (item.kind) {
    case 'issue':
      return markIssueRead(hub, item.id);
    case 'build':
      return acknowledgeBuild(hub, item.id, null);
    default:
      return markPullRequestRead(hub, item.id);
  }
}

async function sendAll(items: AttentionItem[]): Promise<void> {
  const ids = (kind: string) => items.filter((item) => item.kind === kind).map((item) => item.id);
  for (const body of newsReadBatches({ prs: ids('pr'), issues: ids('issue'), builds: ids('build') })) {
    await markNewsRead(hub, body);
  }
}

export function useNewsReads(): NewsReads {
  const queryClient = useQueryClient();
  const toast = useToast();
  const staging = useStaging<string[]>();
  const { staged, stage, undo, undoLast, hold, release } = staging;

  const hidden = useMemo(() => new Set([...staged.values()].flat()), [staged]);

  const send = useCallback(
    async function sendRead(id: string, items: AttentionItem[]): Promise<void> {
      try {
        if (id === ALL) await sendAll(items);
        else await sendOne(items[0]!, id.startsWith(HANDLED));
        void queryClient.invalidateQueries({ queryKey: DEV_KEY });
        // The rows stay away until the overview read after the write no longer lists them.
        await queryClient.invalidateQueries({ queryKey: ['overview'] });
        release(id);
      } catch (error) {
        release(id);
        // Gone or changed on the hub: the next overview shows it as it is now.
        if (isHubError(error, 'not_found') || isHubError(error, 'changed_elsewhere')) {
          void queryClient.invalidateQueries({ queryKey: ['overview'] });
        }
        const final = (['not_found', 'invalid', 'unauthorized', 'changed_elsewhere'] as const).some((code) => isHubError(error, code));
        const again = () => {
          hold(id, items.map(rowKey));
          void sendRead(id, items);
        };
        toast.show({
          text: failureMessage(error),
          ...(final ? {} : { action: { label: commonCopy.retry, onClick: again } }),
        });
      }
    },
    [hold, queryClient, release, toast],
  );

  return useMemo(() => {
    function later(id: string, items: AttentionItem[], text: string) {
      stage(id, items.map(rowKey), () => void send(id, items));
      toast.show({ text, action: { label: commonCopy.cancel, onClick: () => undo(id) } });
    }
    return {
      hidden,
      markRead: (item: AttentionItem) => later(rowKey(item), [item], todayCopy.read.toast),
      ...(offers('needs_you_handled')
        ? { markHandled: (item: AttentionItem) => later(HANDLED + rowKey(item), [item], todayCopy.handled.toast) }
        : {}),
      markAllRead: (items: AttentionItem[]) => {
        const readable = items.filter((item) => readsAsNews(item) && !hidden.has(rowKey(item)));
        if (readable.length > 0) later(ALL, readable, todayCopy.read.allToast);
      },
      undoLast,
    };
  }, [hidden, send, stage, toast, undo, undoLast]);
}
