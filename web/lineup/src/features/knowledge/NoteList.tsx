/**
 * Liste (DESIGN §7.12.8), the map's equal for the keyboard and screen readers: sections by
 * group (or folder, type, most linked, newest), one row per fiche that passes the filters,
 * "dossier · 3 liens", the creation age and the space marker. J / K and the arrows move
 * between rows; Return opens the fiche, and the selection is the map's.
 */

import { paths } from '../../app/links';
import { ListSection } from '../../design/components';
import { compactAge } from '../../shared/format';
import { knowledgeCopy } from './copy';
import { useSavoir } from './context';
import { rowAccessibility, shortFolder, SORTS, type SortMode } from './model';
import { NoteRow } from './parts';

function dayDate(day: string | null): Date | null {
  return day && /^\d{4}-\d{2}-\d{2}$/.test(day) ? new Date(`${day}T12:00:00`) : null;
}

export function NoteList({ indices }: { indices: number[] }) {
  const { graph, display, update, selectedId, select, scope } = useSavoir();
  const sections = graph.sections(indices, display.sort);
  return (
    <div className="klist" data-list>
      <div className="klist__bar">
        <label className="klist__sort">
          <span className="t-subheadline">{knowledgeCopy.sort.label}</span>
          <select
            className="field__input"
            value={display.sort}
            onChange={(event) => update((d) => ({ ...d, sort: event.target.value as SortMode }))}
          >
            {SORTS.map((sort) => (
              <option key={sort} value={sort}>
                {knowledgeCopy.sort[sort]}
              </option>
            ))}
          </select>
        </label>
        <span className="t-caption t-secondary">{knowledgeCopy.count.notes(indices.length)}</span>
      </div>
      {sections.map((section) => (
        <ListSection key={section.id} id={`ksec-${section.id.replace(/[^a-z0-9-]/gi, '_')}`} title={section.title ? `${section.title} · ${section.nodes.length}` : undefined}>
          {section.nodes.map((i) => {
            const node = graph.nodes[i]!;
            const links = graph.linkCount(i);
            const created = dayDate(node.created);
            return (
              <NoteRow
                key={node.id}
                id={node.id}
                title={node.title}
                type={node.type}
                to={paths.note(node.id)}
                context={[shortFolder(node), knowledgeCopy.count.links(links)]}
                trailing={created ? compactAge(created) : null}
                space={scope === 'all' ? node.space : null}
                expired={node.expired}
                media={node.media}
                selected={node.id === selectedId}
                label={rowAccessibility(node, links, graph.similar[i]!.length)}
                onOpen={() => select(node.id, { fly: true })}
              />
            );
          })}
        </ListSection>
      ))}
    </div>
  );
}
