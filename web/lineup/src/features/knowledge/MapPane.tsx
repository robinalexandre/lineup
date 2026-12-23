/**
 * Carte (DESIGN §7.12.5, §7.12.6): the canvas, the « Couleur » menu that doubles as the
 * legend (bottom leading), the zoom, « Vue d'ensemble » and full-screen buttons (bottom
 * trailing), and the captions over the map (layout building, nothing matching).
 */

import { useEffect, useMemo, useRef, useState, useSyncExternalStore, type RefObject } from 'react';
import { Icon } from '../../design/Icon';
import { useLanguage } from '../../shared/i18n';
import { COLOR_MODES, FALLBACK_THEME, legend, readTheme, type ColorMode, type MapTheme } from './colors';
import { knowledgeCopy } from './copy';
import { useSavoir } from './context';
import { GraphMap, type MapHandle } from './GraphMap';
import { hasMedia } from './model';

function useMedia(query: string): boolean {
  return useSyncExternalStore(
    (callback) => {
      const list = window.matchMedia?.(query);
      list?.addEventListener('change', callback);
      return () => list?.removeEventListener('change', callback);
    },
    () => window.matchMedia?.(query).matches ?? false,
    () => false,
  );
}

export function useReducedMotion(): boolean {
  return useMedia('(prefers-reduced-motion: reduce)');
}

/** The map's colours, read again when the appearance or the contrast changes. */
function useMapTheme(ref: RefObject<HTMLElement | null>): MapTheme {
  const dark = useMedia('(prefers-color-scheme: dark)');
  const contrast = useMedia('(prefers-contrast: more)');
  const [theme, setTheme] = useState<MapTheme>(FALLBACK_THEME);
  useEffect(() => {
    if (ref.current) setTheme(readTheme(ref.current));
  }, [ref, dark, contrast]);
  return theme;
}

export interface MapPaneProps {
  visible: Uint8Array;
  visibleIndices: number[];
  selected: number;
  focused: number;
  hits: number[] | null;
  handle: RefObject<MapHandle | null>;
  fullScreen: boolean;
  onToggleFullScreen: () => void;
  onKey: (key: 'next' | 'previous' | 'open' | 'escape') => void;
  onResetFilters: () => void;
  noMatch: boolean;
}

export function MapPane(props: MapPaneProps) {
  const { graph, display, update, select, frame } = useSavoir();
  const rootRef = useRef<HTMLDivElement | null>(null);
  const theme = useMapTheme(rootRef);
  const reducedMotion = useReducedMotion();
  const copy = knowledgeCopy.map;
  const language = useLanguage();
  // The legend holds words of the copy: a new language draws it again.
  const entries = useMemo(
    () => legend(graph, display.colorMode, theme, props.visibleIndices),
    [graph, display.colorMode, theme, props.visibleIndices, language],
  );

  const withMedia = useMemo(
    () => props.visibleIndices.filter((i) => hasMedia(graph.nodes[i]!)).length,
    [graph, props.visibleIndices],
  );

  const selectedNode = props.selected >= 0 ? graph.nodes[props.selected] : undefined;
  const label = `${copy.label(knowledgeCopy.count.notes(graph.count), knowledgeCopy.count.groups(graph.groups.length))}${
    selectedNode ? ` ${copy.selected(selectedNode.title)}` : ''
  }`;

  return (
    <div className="kmap" ref={rootRef}>
      {graph.hasLayout ? (
        <GraphMap
          graph={graph}
          theme={theme}
          colorMode={display.colorMode}
          linkMode={display.linkMode}
          visible={props.visible}
          selected={props.selected}
          focused={props.focused}
          hits={props.hits}
          reducedMotion={reducedMotion}
          label={label}
          describedBy="kmap-hint"
          handle={props.handle}
          onSelect={(index) => select(index >= 0 ? graph.nodes[index]!.id : null)}
          onGroup={(id) => {
            const group = graph.group(id);
            if (group) frame(group.members.filter((i) => props.visible[i]));
          }}
          onKey={props.onKey}
        />
      ) : (
        <p className="kmap__caption">{knowledgeCopy.state.building}</p>
      )}
      <p id="kmap-hint" className="visually-hidden">
        {copy.hint}
      </p>

      {props.noMatch ? (
        <div className="kmap__caption kmap__caption--action" role="status">
          <p>{knowledgeCopy.state.noMatch}</p>
          <button type="button" className="button button--plain" onClick={props.onResetFilters}>
            {knowledgeCopy.state.resetFilters}
          </button>
        </div>
      ) : null}

      {graph.hasLayout ? (
        <>
          <div className="kmap__legend">
            <label className="kmap__color">
              <span className="t-caption t-secondary">{knowledgeCopy.color.label}</span>
              <select
                value={display.colorMode}
                onChange={(event) => update((d) => ({ ...d, colorMode: event.target.value as ColorMode }))}
              >
                {COLOR_MODES.map((mode) => (
                  <option key={mode} value={mode}>
                    {knowledgeCopy.color[mode]}
                  </option>
                ))}
              </select>
            </label>
            <ul className="kmap__entries">
              {entries.map((entry) => (
                <li key={entry.key}>
                  <span className="kmap__swatch" style={{ background: entry.color }} aria-hidden="true" />
                  <span className="kmap__entry-label">{entry.label}</span>
                  <span className="kmap__entry-count">{entry.count}</span>
                </li>
              ))}
              {withMedia > 0 ? (
                <li>
                  <Icon name="photo" size={12} />
                  <span className="kmap__entry-label">{knowledgeCopy.media.title}</span>
                  <span className="kmap__entry-count">{withMedia}</span>
                </li>
              ) : null}
            </ul>
          </div>

          <div className="kmap__controls">
            <MapButton label={copy.zoomIn} onClick={() => props.handle.current?.zoomIn()} path="M12 6v12M6 12h12" />
            <MapButton label={copy.zoomOut} onClick={() => props.handle.current?.zoomOut()} path="M6 12h12" />
            <MapButton
              label={copy.overview}
              onClick={() => props.handle.current?.overview()}
              path="M4 9V5.5A1.5 1.5 0 0 1 5.5 4H9M15 4h3.5A1.5 1.5 0 0 1 20 5.5V9M20 15v3.5a1.5 1.5 0 0 1-1.5 1.5H15M9 20H5.5A1.5 1.5 0 0 1 4 18.5V15"
            />
            <MapButton
              label={props.fullScreen ? copy.fullScreenExit : copy.fullScreen}
              onClick={props.onToggleFullScreen}
              path={props.fullScreen ? 'M10 4v6H4M14 20v-6h6M20 10h-6V4M4 14h6v6' : 'M4 10V4h6M20 14v6h-6M14 4h6v6M10 20H4v-6'}
            />
          </div>
        </>
      ) : null}
    </div>
  );
}

function MapButton({ label, onClick, path }: { label: string; onClick: () => void; path: string }) {
  return (
    <button type="button" className="kmap__button" onClick={onClick} aria-label={label} title={label}>
      <svg viewBox="0 0 24 24" width={16} height={16} aria-hidden="true" focusable="false">
        <path d={path} fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
      </svg>
    </button>
  );
}
