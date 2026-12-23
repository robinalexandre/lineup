/**
 * The search (DESIGN §7.12.9): the instant local match on title, id, topics and folder,
 * then, 250 ms after the last key, the server's full-text and semantic hits under « Dans le
 * texte » with the match marked. Only that section shows skeleton rows while it loads.
 */

import type { UseQueryResult } from '@tanstack/react-query';
import { isHubError } from '../../api/errors';
import type { KBSearchHit, KBSearchResults } from '../../api/kb';
import { paths } from '../../app/links';
import { SkeletonRow } from '../../design/components';
import { knowledgeCopy } from './copy';
import { useSavoir } from './context';
import { rowAccessibility, shortFolder } from './model';
import { NoteRow, Snippet } from './parts';

export function SearchResults({
  query,
  localHits,
  textHits,
  server,
  onShowOnMap,
}: {
  query: string;
  localHits: number[];
  textHits: KBSearchHit[];
  server: UseQueryResult<KBSearchResults>;
  onShowOnMap: () => void;
}) {
  const { graph, select, selectedId, scope, filter, setFilter } = useSavoir();
  const copy = knowledgeCopy.search;
  const total = localHits.length + textHits.length;
  const nothing = total === 0 && !server.isFetching && (server.isSuccess || server.isError);
  return (
    <div className="ksearch" data-list>
      <p className="ksearch__count t-caption t-secondary" aria-live="polite">
        {knowledgeCopy.count.notes(total)}
        {total > 0 ? (
          <button type="button" className="button button--plain" onClick={onShowOnMap}>
            {copy.showOnMap}
          </button>
        ) : null}
      </p>

      {nothing ? (
        <div className="empty-state">
          <p>{copy.none(query)}</p>
          {!filter.showExpired ? (
            <button type="button" className="button button--plain" onClick={() => setFilter((f) => ({ ...f, showExpired: true }))}>
              {copy.includeExpired}
            </button>
          ) : null}
        </div>
      ) : null}

      {localHits.length > 0 ? (
        <section className="kpanel__section">
          <h2 className="t-section-header">{copy.titles}</h2>
          <ul className="list-section__rows">
            {localHits.map((i) => {
              const node = graph.nodes[i]!;
              return (
                <NoteRow
                  key={node.id}
                  id={node.id}
                  title={node.title}
                  type={node.type}
                  to={paths.note(node.id)}
                  context={[shortFolder(node)]}
                  space={scope === 'all' ? node.space : null}
                  expired={node.expired}
                  media={node.media}
                  selected={node.id === selectedId}
                  label={rowAccessibility(node, graph.linkCount(i), graph.similar[i]!.length)}
                  onOpen={() => select(node.id, { fly: true })}
                />
              );
            })}
          </ul>
        </section>
      ) : null}

      <section className="kpanel__section" aria-busy={server.isFetching}>
        <h2 className="t-section-header">{copy.inText}</h2>
        {server.isFetching && textHits.length === 0 ? (
          <ul className="list-section__rows">
            {[0, 1, 2].map((seed) => (
              <SkeletonRow key={seed} seed={seed} />
            ))}
          </ul>
        ) : server.isError ? (
          <p className="kpanel__note">{isHubError(server.error, 'offline') ? copy.offline : copy.failed}</p>
        ) : (
          <ul className="list-section__rows">
            {textHits.map((hit) => (
              <NoteRow
                key={hit.id}
                id={hit.id}
                title={hit.title}
                type={hit.type}
                to={paths.note(hit.id)}
                context={[]}
                space={scope === 'all' ? hit.space : null}
                expired={hit.expired}
                media={hit.media}
                selected={hit.id === selectedId}
                onOpen={() => select(hit.id, { fly: true })}
              >
                {hit.snippet ? (
                  <span className="row__context">
                    <Snippet text={hit.snippet} />
                  </span>
                ) : null}
              </NoteRow>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
