/**
 * Savoir (DESIGN §7.12), the web layout of the Mac one: Carte (or Liste) leading, the side
 * panel trailing with the search, then the selected fiche, or « Filtres » and « Groupes »
 * with nothing selected. The graph is fetched once for every space and the toolbar's scope
 * filters it on the device, so the map never reloads; fiches outside the scope are ghosts.
 * The selected fiche is the URL (`/note/<id>`, the `hub://note/<id>` deep link), so a link
 * The assistant sends lands here with the node selected and the camera on it.
 */

import { useQuery, keepPreviousData } from '@tanstack/react-query';
import { useCallback, useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { useMatch, useNavigate } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { graphQuery, searchKnowledge, type KBGraphResponse } from '../../api/kb';
import { DEEP_LINKS, paths } from '../../app/links';
import { useSession } from '../../auth/session';
import { Banner, EmptyState, FreshnessChip, SkeletonRow } from '../../design/components';
import { commonCopy } from '../../shared/copy';
import { bannerText } from '../../shared/freshness';
import { useScope } from '../../shared/scope';
import { useToast } from '../../shared/toast';
import { knowledgeCopy } from './copy';
import { SavoirContext, type SavoirValue } from './context';
import { useDisplay, type Display, type ViewMode } from './display';
import { FiltersPanel } from './FiltersPanel';
import type { MapHandle } from './GraphMap';
import { GroupsPanel } from './GroupsPanel';
import { MapPane } from './MapPane';
import { activeFilterCount, KnowledgeGraph, matchesFilter, TextMatch, type KBFilter } from './model';
import { NoteCard, type Trail } from './NoteCard';
import { NoteList } from './NoteList';
import { Segmented } from './parts';
import { SearchResults } from './SearchResults';
import { NoteMergesPanel } from './NoteMerges';
import { SessionNotesPanel } from './SessionNotes';
import './knowledge.css';

const SEARCH_DELAY_MS = 250;

export function KnowledgeScreen() {
  const { session } = useSession();
  const query = useQuery({ ...graphQuery(hub), enabled: session !== null });
  const response = query.data?.data;
  const graph = useGraph(response);

  if (!graph || !response) {
    if (query.error && isHubError(query.error)) {
      const error = query.error;
      const retry = { label: commonCopy.retry, onClick: () => void query.refetch() };
      return (
        <div className="knowledge knowledge--state">
          <h1 className="visually-hidden">{knowledgeCopy.title}</h1>
          {error.code === 'not_found' ? (
            <EmptyState>{knowledgeCopy.state.disabled}</EmptyState>
          ) : error.code === 'offline' ? (
            <EmptyState action={retry}>{commonCopy.state.offlineEmpty}</EmptyState>
          ) : (
            <EmptyState action={retry}>{knowledgeCopy.state.unavailable}</EmptyState>
          )}
        </div>
      );
    }
    return (
      <div className="knowledge" aria-busy="true">
        <h1 className="visually-hidden">{knowledgeCopy.title}</h1>
        <div className="knowledge__main">
          <div className="knowledge__stage">
            <div className="kmap">
              <p className="kmap__caption">{knowledgeCopy.state.preparing}</p>
            </div>
          </div>
        </div>
        <aside className="knowledge__side" aria-label={knowledgeCopy.state.preparing}>
          <ul className="list-section__rows">
            {Array.from({ length: 9 }, (_, seed) => (
              <SkeletonRow key={seed} seed={seed} />
            ))}
          </ul>
        </aside>
      </div>
    );
  }

  if (graph.isEmpty) {
    return (
      <div className="knowledge knowledge--state">
        <h1 className="visually-hidden">{knowledgeCopy.title}</h1>
        <EmptyState>{knowledgeCopy.state.empty}</EmptyState>
        <SessionNotesPanel />
      </div>
    );
  }

  return <KnowledgeView graph={graph} response={response} refetch={() => void query.refetch()} />;
}

/** One `KnowledgeGraph` per graph revision; a new revision says how many fiches it brought. */
function useGraph(response: KBGraphResponse | undefined): KnowledgeGraph | null {
  const toast = useToast();
  const ref = useRef<KnowledgeGraph | null>(null);
  const graph = useMemo(() => {
    if (!response) return ref.current;
    if (ref.current?.rev === response.graph.rev) return ref.current;
    return new KnowledgeGraph(response.graph);
  }, [response]);
  useEffect(() => {
    const previous = ref.current;
    if (graph && previous && previous !== graph && previous.hasLayout) {
      toast.show({ text: knowledgeCopy.state.updated(graph.newIds(previous).length) });
    }
    ref.current = graph;
  }, [graph, toast]);
  return graph;
}

function useDebounced(value: string, delay: number): string {
  const [debounced, setDebounced] = useState(value);
  useEffect(() => {
    if (value === '') {
      setDebounced('');
      return;
    }
    const id = window.setTimeout(() => setDebounced(value), delay);
    return () => window.clearTimeout(id);
  }, [value, delay]);
  return debounced;
}

/** The fiches visited in this visit, for the fiche's back and forward chevrons. */
function useTrail(selectedId: string | null, select: (id: string) => void): Trail {
  const [state, setState] = useState<{ ids: string[]; at: number }>({ ids: [], at: -1 });
  const walking = useRef(false);
  useEffect(() => {
    if (!selectedId) return;
    if (walking.current) {
      walking.current = false;
      return;
    }
    setState((s) => (s.ids[s.at] === selectedId ? s : { ids: [...s.ids.slice(0, s.at + 1), selectedId], at: s.at + 1 }));
  }, [selectedId]);
  const go = (step: number) => {
    const at = state.at + step;
    const id = state.ids[at];
    if (!id) return;
    walking.current = true;
    setState({ ...state, at });
    select(id);
  };
  return { canBack: state.at > 0, canForward: state.at < state.ids.length - 1, back: () => go(-1), forward: () => go(1) };
}

function KnowledgeView({ graph, response, refetch }: { graph: KnowledgeGraph; response: KBGraphResponse; refetch: () => void }) {
  const { scope } = useScope();
  const [display, update] = useDisplay();
  const navigate = useNavigate();
  const match = useMatch(`/${DEEP_LINKS.note}`);
  const selectedId = match?.params.id ?? null;
  const mapHandle = useRef<MapHandle | null>(null);
  const [search, setSearch] = useState('');
  const [fullScreen, setFullScreen] = useState(false);
  const [focusedNeighbour, setFocusedNeighbour] = useState(-1);
  const searchRef = useRef<HTMLInputElement | null>(null);

  const filter: KBFilter = useMemo(() => ({ ...display.filter, scope }), [display.filter, scope]);
  const matching = useMemo(() => graph.matching(filter), [graph, filter]);
  const selectedIndex = selectedId ? (graph.indexOf(selectedId) ?? -1) : -1;

  const select = useCallback(
    (id: string | null, options: { fly?: boolean } = {}) => {
      navigate(id ? paths.note(id) : paths.knowledge(), { replace: true });
      const index = id ? graph.indexOf(id) : undefined;
      if (options.fly && index !== undefined) mapHandle.current?.flyTo(index);
    },
    [graph, navigate],
  );
  const frame = useCallback((indices: number[]) => mapHandle.current?.frame(indices), []);
  const overview = useCallback(() => mapHandle.current?.overview(), []);
  const setFilter = useCallback(
    (change: (f: Display['filter']) => Display['filter']) => update((d) => ({ ...d, filter: change(d.filter) })),
    [update],
  );
  const setView = (viewMode: ViewMode) => {
    if (viewMode === 'list') setFullScreen(false);
    update((d) => ({ ...d, viewMode }));
  };

  useEffect(() => setFocusedNeighbour(-1), [selectedId]);
  const trail = useTrail(selectedId, (id) => select(id, { fly: true }));

  // Search: local at once, the server 250 ms after the last key.
  const text = useMemo(() => new TextMatch(search), [search]);
  const searching = !text.isEmpty;
  const debounced = useDebounced(search.trim(), SEARCH_DELAY_MS);
  const server = useQuery({
    queryKey: ['kb', 'search', debounced, scope, filter.showExpired] as const,
    queryFn: ({ signal }) => searchKnowledge(hub, { q: debounced, space: scope, expired: filter.showExpired }, signal),
    enabled: debounced.length > 0,
    gcTime: 0,
    staleTime: 0,
    retry: false,
    placeholderData: keepPreviousData,
  });
  const localHits = useMemo(() => {
    if (!searching) return [];
    return graph.matching(filter, text).sort((a, b) => text.rank(graph.nodes[b]!) - text.rank(graph.nodes[a]!));
  }, [graph, filter, text, searching]);
  const textHits = useMemo(() => {
    const results = server.data;
    if (!searching || !results || results.q.trim() !== search.trim()) return [];
    const local = new Set(localHits.map((i) => graph.nodes[i]!.id));
    return results.hits.filter((hit) => {
      if (local.has(hit.id)) return false;
      const node = graph.node(hit.id);
      return node ? matchesFilter(node, filter) : true;
    });
  }, [server.data, searching, search, localHits, graph, filter]);
  const hits = useMemo(() => {
    if (!searching) return null;
    const extra = textHits.map((hit) => graph.indexOf(hit.id)).filter((i): i is number => i !== undefined);
    return [...localHits, ...extra];
  }, [searching, localHits, textHits, graph]);

  const visible = useMemo(() => {
    const mask = new Uint8Array(graph.count);
    if (hits) for (const i of hits) mask[i] = 1;
    else for (const i of matching) mask[i] = 1;
    return mask;
  }, [graph, hits, matching]);
  const visibleIndices = hits ?? matching;
  const noMatch = matching.length === 0 && (activeFilterCount(filter) > 0 || scope !== 'all');

  const stepNeighbour = (forward: boolean) => {
    if (selectedIndex < 0) return;
    const ids = graph.neighbours(selectedIndex).map((n) => n.index);
    if (ids.length === 0) return;
    const at = ids.indexOf(focusedNeighbour);
    const next = at === -1 ? (forward ? 0 : ids.length - 1) : (at + (forward ? 1 : -1) + ids.length) % ids.length;
    setFocusedNeighbour(ids[next]!);
  };

  const escape = () => {
    if (selectedId) select(null);
    else if (search) setSearch('');
    else if (fullScreen) setFullScreen(false);
    else return false;
    return true;
  };

  const onMapKey = (key: 'next' | 'previous' | 'open' | 'escape') => {
    if (key === 'next' || key === 'previous') stepNeighbour(key === 'next');
    else if (key === 'open' && focusedNeighbour >= 0) select(graph.nodes[focusedNeighbour]!.id, { fly: true });
    else if (key === 'escape') escape();
  };

  const onRootKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      if (event.target === searchRef.current && search) {
        setSearch('');
        event.preventDefault();
        return;
      }
      if (escape()) event.preventDefault();
    } else if (event.key === 'f' && (event.ctrlKey || event.metaKey) && !event.shiftKey) {
      event.preventDefault();
      searchRef.current?.focus();
    }
  };

  const submitSearch = () => {
    const first = hits?.[0];
    if (first !== undefined) select(graph.nodes[first]!.id, { fly: true });
  };

  const value: SavoirValue = {
    graph,
    scope,
    filter,
    display,
    update,
    setFilter,
    matching,
    selectedId,
    select,
    frame,
    overview,
  };

  const kb = response.sources?.kb;
  const freshness = kb ? { source: 'kb' as const, value: kb } : null;
  const stale = freshness ? bannerText(freshness) : null;
  const listIndices = hits ?? matching;

  return (
    <SavoirContext.Provider value={value}>
      <div
        className={`knowledge${fullScreen ? ' is-fullscreen' : ''}${selectedId ? ' has-fiche' : ''}`}
        onKeyDown={onRootKey}
      >
        <h1 className="visually-hidden">{knowledgeCopy.title}</h1>
        <div className="knowledge__main">
          <div className="knowledge__bar">
            <Segmented<ViewMode>
              label={knowledgeCopy.view.label}
              value={display.viewMode}
              options={[
                { value: 'map', label: knowledgeCopy.view.map },
                { value: 'list', label: knowledgeCopy.view.list },
              ]}
              onChange={setView}
            />
            <span className="knowledge__summary t-caption t-secondary">
              {knowledgeCopy.summary(graph.count, graph.groups.length)}
            </span>
            {freshness ? <FreshnessChip freshness={freshness} /> : null}
          </div>
          {stale ? (
            <div className="knowledge__banner">
              <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: refetch }}>
                {stale}
              </Banner>
            </div>
          ) : null}
          <div className="knowledge__stage">
            {display.viewMode === 'map' && graph.hasLayout ? (
              <MapPane
                visible={visible}
                visibleIndices={visibleIndices}
                selected={selectedIndex}
                focused={focusedNeighbour}
                hits={hits}
                handle={mapHandle}
                fullScreen={fullScreen}
                onToggleFullScreen={() => setFullScreen((on) => !on)}
                onKey={onMapKey}
                onResetFilters={() => setFilter(() => ({ categories: [], folders: [], topics: [], withMedia: false, showExpired: false }))}
                noMatch={noMatch}
              />
            ) : (
              <>
                {!graph.hasLayout && display.viewMode === 'map' ? <p className="knowledge__note">{knowledgeCopy.state.building}</p> : null}
                <NoteList indices={listIndices} />
              </>
            )}
          </div>
        </div>
        <aside className="knowledge__side" aria-label={knowledgeCopy.title}>
          <div className="knowledge__search">
            <input
              ref={searchRef}
              type="search"
              className="field__input"
              placeholder={knowledgeCopy.search.prompt}
              aria-label={knowledgeCopy.search.label}
              value={search}
              onChange={(event) => setSearch(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === 'Enter') {
                  event.preventDefault();
                  submitSearch();
                }
              }}
            />
          </div>
          <div className="knowledge__panel">
            {selectedId ? (
              <NoteCard key={selectedId} id={selectedId} trail={trail} onClose={() => select(null)} />
            ) : searching ? (
              <SearchResults
                query={search.trim()}
                localHits={localHits}
                textHits={textHits}
                server={server}
                onShowOnMap={() => {
                  setView('map');
                  if (hits?.length) frame(hits);
                }}
              />
            ) : (
              <>
                <FiltersPanel />
                <GroupsPanel />
                <NoteMergesPanel />
                <SessionNotesPanel />
              </>
            )}
          </div>
        </aside>
      </div>
    </SavoirContext.Provider>
  );
}
