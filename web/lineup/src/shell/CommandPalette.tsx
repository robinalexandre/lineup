/**
 * Ctrl/⌘ K (DESIGN §3.5): one field over everything Recherche finds (the cached items, the
 * sessions in full text, the verbs and the places), fully keyboard driven: ↑ ↓ choose,
 * Entrée opens, Ctrl/⌘ Entrée lists the item's actions, Échap goes back or closes. Focus is
 * trapped while it is open and given back after.
 */

import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react';
import { searchCopy } from '../features/search/copy';
import { itemActions, recents, sections, sessionItem, type SearchGroup, type SearchItem } from '../features/search/engine';
import { buildRows, isOption, ResultsList, sessionCommand, type Option } from '../features/search/SearchResults';
import { useRunCommand, useSearchIndex, useSessionsGroup } from '../features/search/useSearch';
import { Icon } from '../design/Icon';
import { useNow } from '../shared/hooks';
import { modLabel } from './sessionKeys';
import { useScope } from '../shared/scope';

export function CommandPalette({ onClose }: { onClose: () => void }) {
  const { scope } = useScope();
  const [query, setQuery] = useState('');
  const [active, setActive] = useState(0);
  const [actionsOf, setActionsOf] = useState<SearchItem | null>(null);
  const [expanded, setExpanded] = useState<ReadonlySet<SearchGroup>>(new Set());
  const input = useRef<HTMLInputElement>(null);
  const dialog = useRef<HTMLDivElement>(null);
  const now = useNow(60_000);
  const index = useSearchIndex(true);
  const sessions = useSessionsGroup(actionsOf ? '' : query, false);
  const run = useRunCommand();

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    input.current?.focus();
    return () => previous?.focus?.();
  }, []);

  const rows = useMemo(() => {
    if (actionsOf) {
      return buildRows([{ kind: 'itemActions', entries: itemActions(actionsOf, window.location.origin), total: 0 }], null, { query });
    }
    const found = sections(query, { items: index.items, inbox: index.inbox, recents: recents.items(), scope, limit: 5 });
    return buildRows(found, sessions, { expanded, query });
  }, [actionsOf, query, index.items, index.inbox, scope, sessions, expanded]);
  const options = rows.filter(isOption);

  useEffect(() => {
    setActive((value) => Math.min(value, Math.max(options.length - 1, 0)));
  }, [options.length]);

  const choose = (option: Option) => {
    if (option.type === 'more') {
      if (option.command.kind === 'expand') {
        const group = option.command.group;
        setExpanded((set) => new Set([...set, group]));
        return;
      }
      onClose();
      run(option.command, { query });
      return;
    }
    onClose();
    if (option.type === 'session') {
      run(sessionCommand(option.result), { itemId: `session:${option.result.session.id}`, query });
    } else {
      run(option.entry.command, { itemId: option.entry.item?.id, query });
    }
  };

  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault();
      if (actionsOf) setActionsOf(null);
      else onClose();
    } else if (event.key === 'ArrowDown') {
      event.preventDefault();
      setActive((i) => Math.min(i + 1, options.length - 1));
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      setActive((i) => Math.max(i - 1, 0));
    } else if (event.key === 'Enter') {
      const option = options[active];
      if (!option) return;
      event.preventDefault();
      if (event.metaKey || event.ctrlKey) {
        const item =
          option.type === 'entry'
            ? option.entry.item
            : option.type === 'session'
              ? sessionItem(option.result.session, option.result.hits[0]?.stream === 'main' ? option.result.hits[0]?.index : undefined)
              : undefined;
        if (item) {
          setActionsOf(item);
          setActive(0);
          return;
        }
      }
      choose(option);
    } else if (event.key === 'Tab') {
      const focusable = dialog.current?.querySelectorAll<HTMLElement>('input, button');
      if (!focusable || focusable.length === 0) return;
      const first = focusable[0]!;
      const last = focusable[focusable.length - 1]!;
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    }
  };

  return (
    <div className="palette-backdrop" onMouseDown={onClose}>
      <div
        className="palette"
        role="dialog"
        aria-modal="true"
        aria-label={searchCopy.paletteTitle}
        ref={dialog}
        onKeyDown={onKey}
        onMouseDown={(event) => event.stopPropagation()}
      >
        <div className="palette__field">
          <Icon name="search" size={16} />
          {actionsOf ? <span className="palette__crumb">{actionsOf.title}</span> : null}
          <input
            ref={input}
            value={actionsOf ? '' : query}
            readOnly={actionsOf !== null}
            onChange={(event) => {
              setQuery(event.target.value);
              setActive(0);
              setExpanded(new Set());
            }}
            placeholder={searchCopy.paletteField}
            aria-label={searchCopy.paletteField}
            aria-controls="palette-results"
            aria-activedescendant={options[active] ? `palette-results-option-${active}` : undefined}
            autoComplete="off"
            spellCheck={false}
          />
        </div>
        <div className="palette__results">
          <ResultsList
            id="palette-results"
            rows={rows}
            active={active}
            onActive={setActive}
            onChoose={choose}
            showsSpace={scope === 'all'}
            now={now}
            label={searchCopy.results}
          />
        </div>
        <p className="palette__foot t-caption t-secondary">
          {searchCopy.paletteHint}
          <span className="palette__keys">
            <kbd>↑↓</kbd> {searchCopy.hint.move} <kbd>↩</kbd> {searchCopy.hint.open} <kbd>{modLabel('Enter')}</kbd> {searchCopy.hint.actions}
          </span>
        </p>
      </div>
    </div>
  );
}
