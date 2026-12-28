/**
 * « Fiches regroupées » (docs/hub-api.md §14.9): what the night brought together, and the way
 * back. Nothing while there is none, nor on a server without them.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId } from 'react';
import { Link } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { noteMergesKey, noteMergesQuery, undoNoteMerge, type NoteMerge } from '../../api/kb';
import { paths } from '../../app/links';
import { offers } from '../../shared/assistant';
import { useToast } from '../../shared/toast';
import { longDay } from './model';
import { noteMergesCopy as copy } from './noteMergesCopy';

export function NoteMergesPanel() {
  const query = useQuery({ ...noteMergesQuery(hub), enabled: offers('kb_merge_notes') });
  const title = useId();
  const merges = query.data?.merges;
  if (!merges?.length) return null;
  return (
    <section className="kpanel__section" aria-labelledby={title}>
      <h2 className="kpanel__title t-section-header" id={title}>
        {copy.title}
      </h2>
      <p className="kpanel__note t-caption">{copy.help}</p>
      {merges.map((merge) => (
        <MergeRow key={merge.id} merge={merge} />
      ))}
    </section>
  );
}

function MergeRow({ merge }: { merge: NoteMerge }) {
  const client = useQueryClient();
  const toast = useToast();
  const undo = useMutation({
    mutationFn: () => undoNoteMerge(hub, merge.id),
    onSuccess: (after) => {
      client.setQueryData(noteMergesKey, after);
      toast.show({ text: copy.undone });
    },
    onError: (error) => {
      const changed = isHubError(error) && error.body?.code === 'changed';
      toast.show({ text: changed ? copy.changed : copy.failed });
    },
  });
  return (
    <div className="form-row">
      <div>
        <Link to={paths.note(merge.name)}>{merge.title}</Link>
        <p className="kpanel__note t-caption">
          {[longDay(merge.at.slice(0, 10)), copy.from(merge.notes)].filter(Boolean).join(' · ')}
        </p>
      </div>
      <button type="button" className="button" aria-label={copy.undoNamed(merge.title)} disabled={undo.isPending} onClick={() => undo.mutate()}>
        {copy.undo}
      </button>
    </div>
  );
}
