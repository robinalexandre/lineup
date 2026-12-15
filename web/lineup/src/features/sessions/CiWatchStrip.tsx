/**
 * A session's PR news above its transcript (docs/hub-api.md §8.13): the CI and review events
 * as lines, and the switch that fixes failed checks by itself. A browser can turn it off but
 * not on: that stays with a trusted Apple app.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { getCiWatch, setCiWatch, type CiWatchState } from '../../api/ciWatch';
import { hub } from '../../api/hub';
import { useToast } from '../../shared/toast';
import { ciWatchCopy } from './ciWatchCopy';
import { eventLine } from './ciWatch';
import { Glyph } from './Glyph';
import { livePoll } from './queries';
import { remoteErrorText } from './remote/model';
import './ciWatch.css';

const SHOWN = 6;

export function CiWatchStrip({ sessionId }: { sessionId: string }) {
  const copy = ciWatchCopy;
  const key = ['sessions', 'ci-watch', sessionId] as const;
  const queryClient = useQueryClient();
  const toast = useToast();
  const [open, setOpen] = useState(false);
  const listId = useId();
  const query = useQuery({ queryKey: key, queryFn: ({ signal }) => getCiWatch(hub, sessionId, signal), refetchInterval: livePoll(), staleTime: 15_000 });
  const off = useMutation({
    mutationFn: (max: number) => setCiWatch(hub, sessionId, false, max),
    onSuccess: (state: CiWatchState) => {
      queryClient.setQueryData(key, state);
      toast.show({ text: copy.turnedOff });
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const state = query.data;
  if (!state) return null;
  const { watch, events } = state;
  if (events.length === 0 && !watch.enabled && !watch.has_open_pr) return null;
  const lines = open ? events : events.slice(-SHOWN);
  const sends = events.filter((event) => event.kind === 'auto_send');
  return (
    <section className="ci-watch" aria-label={copy.label}>
      <button type="button" className="ci-watch__head" aria-expanded={open} aria-controls={listId} title={open ? copy.hide : copy.show} onClick={() => setOpen((value) => !value)}>
        <span className="t-subheadline">{copy.title}</span>
        <span className="ci-watch__last t-footnote t-secondary" data-hub-content>
          {events.length > 0 ? eventLine(events[events.length - 1]!) : copy.noEvents}
        </span>
        <Glyph name="chevronUp" size={13} className={open ? undefined : 'is-flipped'} />
      </button>
      <ul id={listId} className="ci-watch__lines t-footnote" hidden={!open}>
        {lines.map((event) => (
          <li key={event.id} className={`ci-watch__line is-${event.kind}`} data-hub-content>
            {eventLine(event)}
          </li>
        ))}
      </ul>
      <div className="ci-watch__switch form-row form-toggle">
        <label>
          <span>{copy.switchLabel(watch.max_attempts)}</span>
          <input type="checkbox" role="switch" checked={watch.enabled} disabled={!watch.enabled || off.isPending} onChange={() => off.mutate(watch.max_attempts)} />
        </label>
        <p className="t-footnote t-secondary">
          {watch.enabled ? copy.attempts(watch.attempts, watch.max_attempts) : watch.stopped ? copy.event.auto_stop(copy.stop[watch.stopped] ?? watch.stopped) : copy.note}
        </p>
        {sends.length > 0 ? <p className="t-footnote t-secondary">{copy.autoSends}{' '}: {sends.length}</p> : null}
      </div>
    </section>
  );
}
