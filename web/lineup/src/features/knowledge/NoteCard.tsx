/**
 * The fiche (DESIGN §7.12.7): type and space, title and id, the facts (folder and topics that
 * filter the map, dates, who wrote it), the body as safe markdown with wikilinks that walk the
 * map, then Liens, Proches and Même sujet. The header renders from the graph at once; the
 * body shows three skeleton lines while it loads. After a fiche opens, its neighbours are
 * fetched quietly (8 at most) so walking the graph is instant.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, type ReactNode } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { mediaOf, noteQuery, type KBNoteDetail, type NoteRef } from '../../api/kb';
import { BASE_PATH, paths } from '../../app/links';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { knowledgeCopy } from './copy';
import { useSavoir } from './context';
import { Markdown } from './markdown';
import { folderKey, relationWord, scoreText, shortDay, shortFolder, longDay, sourceWord, toggled, typeWord, type Relation } from './model';
import { NoteMedia } from './NoteMedia';
import { NoteRow, TypeGlyph } from './parts';

export interface Trail {
  canBack: boolean;
  canForward: boolean;
  back: () => void;
  forward: () => void;
}

const PREFETCH = 8;

export function NoteCard({ id, trail, onClose }: { id: string; trail: Trail; onClose: () => void }) {
  const { graph, scope, select, setFilter, frame } = useSavoir();
  const toast = useToast();
  const queryClient = useQueryClient();
  const node = graph.node(id);
  const query = useQuery({ ...noteQuery(hub, id, node?.rev), retry: false });
  const detail = query.data;
  const note = detail?.note;
  const copy = knowledgeCopy.fiche;

  const gone = isHubError(query.error, 'not_found');
  useEffect(() => {
    if (!gone) return;
    toast.show({ text: knowledgeCopy.state.gone });
    select(null);
    void queryClient.invalidateQueries({ queryKey: ['kb', 'graph'] });
  }, [gone, toast, select, queryClient]);

  useEffect(() => {
    if (!detail) return;
    const index = graph.indexOf(id);
    if (index === undefined) return;
    for (const neighbour of graph.neighbours(index).slice(0, PREFETCH)) {
      const other = graph.nodes[neighbour.index]!;
      void queryClient.prefetchQuery({ ...noteQuery(hub, other.id, other.rev), retry: false });
    }
  }, [detail, graph, id, queryClient]);

  const head = note ?? node;
  if (!head) {
    return (
      <article className="kcard" aria-busy={query.isPending}>
        <CardBar trail={trail} onClose={onClose} />
        {query.isPending ? <BodySkeleton /> : <p className="kpanel__note">{copy.unavailable}</p>}
      </article>
    );
  }

  const index = graph.indexOf(id);
  const selectRef = (ref: NoteRef) => select(ref.id, { fly: true });

  const facts: ReactNode[] = [];
  const created = longDay(head.created);
  if (created) facts.push(<span key="created">{copy.created(created)}</span>);
  const until = shortDay(head.valid_until);
  if (until) {
    facts.push(
      head.expired ? (
        <span key="until" className="tone-text--pending">
          {copy.expiredSince(until)}
        </span>
      ) : (
        <span key="until">{copy.validUntil(until)}</span>
      ),
    );
  }
  const trustWord = copy.trust[head.trust as keyof typeof copy.trust];
  const origin = [trustWord, sourceWord(note?.source)].filter(Boolean).join(' · ');
  if (origin) facts.push(<span key="origin">{origin}</span>);

  const links = mergeLinks(detail);
  const linkCount = detail ? links.length : index !== undefined ? graph.linkCount(index) : 0;
  const similar = detail?.similar ?? [];
  const thirdParty = head.trust === 'third-party';
  const missing = new Set(detail?.links.missing ?? []);
  const wikilink = (name: string, label: string, key: string) => {
    const target = graph.node(name);
    if (!target && (missing.has(name) || detail)) {
      return (
        <span key={key} className="kmd__missing" title={copy.missingLink}>
          {label}
          <span className="visually-hidden">, {copy.missingLink}</span>
        </span>
      );
    }
    return (
      <button key={key} type="button" className="kmd__wikilink" onClick={() => select(name, { fly: true })}>
        {label}
      </button>
    );
  };

  const copyText = (text: string, done: string) => {
    void navigator.clipboard?.writeText(text).then(
      () => toast.show({ text: done }),
      () => undefined,
    );
  };

  return (
    <article className="kcard" aria-labelledby="kcard-title">
      <CardBar trail={trail} onClose={onClose}>
        <span className={`kcard__type ktext--${typeKey(head.type)}`}>
          <TypeGlyph type={head.type} expired={head.expired} size={14} />
          {typeWord(head.type)}
        </span>
        <span className="kcard__space">
          {commonCopy.space[head.space]}
        </span>
      </CardBar>

      <h2 className="kcard__title t-title2" id="kcard-title" lang="und">
        {head.title}
      </h2>
      <p className="kcard__id t-mono">{head.id}</p>

      <div className="kcard__facts">
        <button
          type="button"
          className="kchip"
          title={copy.filterHint}
          onClick={() => setFilter((f) => ({ ...f, folders: toggled(f.folders, folderKey(head)) }))}
        >
          <svg viewBox="0 0 24 24" width={12} height={12} aria-hidden="true" focusable="false">
            <path
              d="M3 7.5A1.5 1.5 0 0 1 4.5 6h4l2 2h9A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5z"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.8"
            />
          </svg>
          {shortFolder(head)}
        </button>
        {head.topics.map((topic) => (
          <button
            key={topic}
            type="button"
            className="kchip"
            title={copy.filterHint}
            onClick={() => setFilter((f) => ({ ...f, topics: toggled(f.topics, topic) }))}
          >
            {topic}
          </button>
        ))}
      </div>
      {facts.length > 0 ? <p className="kcard__dates t-subheadline">{facts.reduce<ReactNode[]>((acc, f, i) => (i ? [...acc, ' · ', f] : [f]), [])}</p> : null}

      <div className="kcard__actions">
        {index !== undefined ? (
          <>
            <button type="button" className="button button--plain" onClick={() => frame([index])}>
              {knowledgeCopy.action.center}
            </button>
            <button
              type="button"
              className="button button--plain"
              onClick={() => frame([index, ...graph.neighbours(index).map((n) => n.index)])}
            >
              {knowledgeCopy.action.neighbours}
            </button>
          </>
        ) : null}
        <button
          type="button"
          className="button button--plain"
          onClick={() => copyText(`${window.location.origin}${BASE_PATH}${paths.note(head.id)}`, knowledgeCopy.copied.link)}
        >
          {knowledgeCopy.action.copyLink}
        </button>
        <button type="button" className="button button--plain" onClick={() => copyText(`kb show ${head.id}`, knowledgeCopy.copied.command)}>
          {knowledgeCopy.action.copyCommand}
        </button>
      </div>

      <div className="kcard__body" aria-busy={query.isPending}>
        {note ? (
          <>
            <NoteMedia key={note.id} id={note.id} title={note.title} items={mediaOf(note)} />
            {thirdParty ? <p className="banner">{copy.externalLinks}</p> : null}
            <Markdown source={note.body} options={{ wikilink, webLinks: !thirdParty }} />
            {note.truncated ? <p className="kpanel__note">{copy.truncated}</p> : null}
          </>
        ) : query.isPending ? (
          <BodySkeleton />
        ) : (
          <div className="empty-state">
            <p>{isHubError(query.error, 'offline') ? copy.notOpened : copy.unavailable}</p>
            <button type="button" className="button button--plain" onClick={() => void query.refetch()}>
              {commonCopy.retry}
            </button>
          </div>
        )}
      </div>

      {detail ? (
        <>
          <NeighbourSection title={copy.links(linkCount)} empty={links.length === 0}>
            {links.map(({ ref, relation }) => (
              <RefRow key={ref.id} reference={ref} context={[relationWord(relation)]} scope={scope} onOpen={() => selectRef(ref)} />
            ))}
          </NeighbourSection>
          {detail.links.missing.length > 0 ? <p className="kpanel__note t-caption">{copy.missing(detail.links.missing.length)}</p> : null}
          <NeighbourSection title={copy.similar(similar.length)} empty={similar.length === 0}>
            {similar.map(({ note: ref, score }) => (
              <RefRow
                key={ref.id}
                reference={ref}
                context={[relationWord('similar', score)]}
                trailing={scoreText(score)}
                scope={scope}
                onOpen={() => selectRef(ref)}
              />
            ))}
          </NeighbourSection>
          {detail.same_topic.length > 0 ? (
            <details className="kcard__same">
              <summary className="t-section-header">{copy.sameTopic}</summary>
              {detail.same_topic.map((group) => (
                <section key={group.topic} className="kcard__topic">
                  <h4 className="t-subheadline">{group.topic}</h4>
                  <ul>
                    {group.notes.map((ref) => (
                      <RefRow key={ref.id} reference={ref} context={[]} scope={scope} onOpen={() => selectRef(ref)} />
                    ))}
                  </ul>
                </section>
              ))}
            </details>
          ) : null}
        </>
      ) : null}
    </article>
  );
}

function typeKey(type: string): string {
  return ['project', 'feedback', 'fact', 'reference', 'decision'].includes(type) ? type : 'other';
}

/** Cited and citing fiches as one list: "cite", "citée par", or "liens dans les deux sens". */
export function mergeLinks(detail: KBNoteDetail | undefined): { ref: NoteRef; relation: Relation }[] {
  if (!detail) return [];
  const outs = new Map(detail.links.out.map((ref) => [ref.id, ref]));
  const ins = new Map(detail.links.in.map((ref) => [ref.id, ref]));
  const result: { ref: NoteRef; relation: Relation }[] = [];
  for (const ref of detail.links.out) result.push({ ref, relation: ins.has(ref.id) ? 'both' : 'cites' });
  for (const ref of detail.links.in) if (!outs.has(ref.id)) result.push({ ref, relation: 'citedBy' });
  return result;
}

function CardBar({ trail, onClose, children }: { trail: Trail; onClose: () => void; children?: ReactNode }) {
  const copy = knowledgeCopy.fiche;
  return (
    <header className="kcard__bar">
      <span className="kcard__kind">{children}</span>
      <span className="kcard__nav">
        <button type="button" className="button button--icon" disabled={!trail.canBack} onClick={trail.back} aria-label={copy.back} title={copy.back}>
          <svg viewBox="0 0 24 24" width={14} height={14} aria-hidden="true" focusable="false">
            <path d="m15 5-7 7 7 7" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
          </svg>
        </button>
        <button
          type="button"
          className="button button--icon"
          disabled={!trail.canForward}
          onClick={trail.forward}
          aria-label={copy.forward}
          title={copy.forward}
        >
          <svg viewBox="0 0 24 24" width={14} height={14} aria-hidden="true" focusable="false">
            <path d="m9 5 7 7-7 7" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
          </svg>
        </button>
        <button type="button" className="button button--icon" onClick={onClose} aria-label={copy.close} title={copy.close}>
          <svg viewBox="0 0 24 24" width={14} height={14} aria-hidden="true" focusable="false">
            <path d="M6 6l12 12M18 6 6 18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
          </svg>
        </button>
      </span>
    </header>
  );
}

function BodySkeleton() {
  return (
    <div className="kcard__skeleton" aria-label={knowledgeCopy.fiche.loading}>
      <span className="skeleton" style={{ width: '92%' }} />
      <span className="skeleton" style={{ width: '84%' }} />
      <span className="skeleton" style={{ width: '60%' }} />
    </div>
  );
}

function NeighbourSection({ title, empty, children }: { title: string; empty: boolean; children: ReactNode }) {
  if (empty) return null;
  return (
    <section className="kcard__section">
      <h3 className="t-section-header">{title}</h3>
      <ul className="list-section__rows">{children}</ul>
    </section>
  );
}

function RefRow({
  reference,
  context,
  trailing,
  scope,
  onOpen,
}: {
  reference: NoteRef;
  context: string[];
  trailing?: string;
  scope: string;
  onOpen: () => void;
}) {
  return (
    <NoteRow
      id={reference.id}
      title={reference.title}
      type={reference.type}
      to={paths.note(reference.id)}
      replace
      context={context}
      trailing={trailing ?? null}
      space={scope === 'all' ? reference.space : null}
      expired={reference.expired}
      label={[reference.title, ...context, reference.expired ? knowledgeCopy.row.expired : ''].filter(Boolean).join(', ')}
      onOpen={onOpen}
    />
  );
}
