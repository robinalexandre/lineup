/**
 * What Savoir remembers on this browser (DESIGN §7.12.10): the filters, the colour, the
 * links shown, the sort, "Groupes" by subject or by source, Carte or Liste. The search is
 * not remembered, and the space is the toolbar's scope.
 */

import { useCallback, useState } from 'react';
import { COLOR_MODES, type ColorMode, type LinkMode } from './colors';
import { CATEGORIES, SORTS, type KBCategory, type KBFilter, type SortMode } from './model';

export type GroupsMode = 'byTopic' | 'bySource';
export type ViewMode = 'map' | 'list';

export interface Display {
  filter: Omit<KBFilter, 'scope'>;
  colorMode: ColorMode;
  linkMode: LinkMode;
  sort: SortMode;
  groupsMode: GroupsMode;
  viewMode: ViewMode;
}

export const DEFAULT_DISPLAY: Display = {
  filter: { categories: [], folders: [], topics: [], withMedia: false, showExpired: false },
  colorMode: 'type',
  linkMode: 'links',
  sort: 'byGroup',
  groupsMode: 'byTopic',
  viewMode: 'map',
};

const KEY = 'lineup.knowledge.v1';

const strings = (value: unknown): string[] => (Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string') : []);

/** A stored value read field by field: anything unexpected falls back to the default. */
export function readDisplay(raw: string | null): Display {
  if (!raw) return DEFAULT_DISPLAY;
  let value: Record<string, unknown>;
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object') return DEFAULT_DISPLAY;
    value = parsed as Record<string, unknown>;
  } catch {
    return DEFAULT_DISPLAY;
  }
  const filter = (value.filter && typeof value.filter === 'object' ? value.filter : {}) as Record<string, unknown>;
  const pick = <T extends string>(v: unknown, allowed: readonly T[], fallback: T): T =>
    allowed.includes(v as T) ? (v as T) : fallback;
  return {
    filter: {
      categories: strings(filter.categories).filter((c): c is KBCategory => (CATEGORIES as readonly string[]).includes(c)),
      folders: strings(filter.folders),
      topics: strings(filter.topics),
      withMedia: filter.withMedia === true,
      showExpired: filter.showExpired === true,
    },
    colorMode: pick(value.colorMode, COLOR_MODES, DEFAULT_DISPLAY.colorMode),
    linkMode: pick(value.linkMode, ['links', 'linksAndSimilar'] as const, DEFAULT_DISPLAY.linkMode),
    sort: pick(value.sort, SORTS, DEFAULT_DISPLAY.sort),
    groupsMode: pick(value.groupsMode, ['byTopic', 'bySource'] as const, DEFAULT_DISPLAY.groupsMode),
    viewMode: pick(value.viewMode, ['map', 'list'] as const, DEFAULT_DISPLAY.viewMode),
  };
}

function load(): Display {
  try {
    return readDisplay(window.localStorage.getItem(KEY));
  } catch {
    return DEFAULT_DISPLAY;
  }
}

export function useDisplay(): [Display, (change: (display: Display) => Display) => void] {
  const [display, setDisplay] = useState<Display>(load);
  const update = useCallback((change: (display: Display) => Display) => {
    setDisplay((current) => {
      const next = change(current);
      try {
        window.localStorage.setItem(KEY, JSON.stringify(next));
      } catch {
        // Not remembered: the choice still holds until the window closes.
      }
      return next;
    });
  }, []);
  return [display, update];
}
