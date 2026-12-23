/**
 * The graph of `GET /kb/graph` with the lookups every part of Savoir needs, built once per
 * graph revision (the native `KnowledgeGraph`, `KBFilter` and `KBTextMatch` of HubCore):
 * ids, neighbours, groups, sources, list sections, facets, the filters and the local search.
 */

import type { KBCluster, KBGraph, KBMediaKind, KBNode, KBRoot } from '../../api/kb';
import type { Scope } from '../../api/types';
import { commonCopy } from '../../shared/copy';
import { locale } from '../../shared/i18n';
import { knowledgeCopy } from './copy';

// --- Categories, folders ------------------------------------------------------------------

/** Nine kb types folded into six map colours (DESIGN §7.12.5). */
export const CATEGORIES = ['project', 'feedback', 'fact', 'reference', 'decision', 'other'] as const;
export type KBCategory = (typeof CATEGORIES)[number];

export function categoryOf(type: string): KBCategory {
  return (CATEGORIES as readonly string[]).includes(type) && type !== 'other' ? (type as KBCategory) : 'other';
}

const ROOT_ORDER: Record<string, number> = { knowledge: 0, memory: 1, assistant: 2, 'memory-repos': 3, 'memory-folders': 4 };

export function rootOrder(root: KBRoot): number {
  return ROOT_ORDER[root] ?? 5;
}

/** One folder for the whole root: its notes are not split by project. */
export function isFlatRoot(root: KBRoot): boolean {
  return root === 'knowledge' || root === 'memory' || root === 'assistant';
}

/** A folder of the Dossier filter, as `root/project` (`knowledge/`, `memory-repos/widgets`). */
export type FolderKey = string;

export function folderKey(node: Pick<KBNode, 'root' | 'project'>): FolderKey {
  return `${node.root}/${isFlatRoot(node.root) ? '' : node.project}`;
}

export function parseFolderKey(key: FolderKey): { root: KBRoot; project: string } {
  const slash = key.indexOf('/');
  return { root: key.slice(0, slash) as KBRoot, project: key.slice(slash + 1) };
}

export function compareFolders(a: FolderKey, b: FolderKey): number {
  const fa = parseFolderKey(a);
  const fb = parseFolderKey(b);
  return rootOrder(fa.root) - rootOrder(fb.root) || (fa.project < fb.project ? -1 : fa.project > fb.project ? 1 : 0);
}

export function rootWord(root: KBRoot): string {
  return root === '' ? knowledgeCopy.root.unknown : (knowledgeCopy.root[root] ?? knowledgeCopy.root.unknown);
}

/** "Connaissances", "Dépôts › widgets". */
export function folderWord(key: FolderKey): string {
  const { root, project } = parseFolderKey(key);
  return project ? `${rootWord(root)} › ${project}` : rootWord(root);
}

/** The folder chip and the list context: the project, or the root's name. */
export function shortFolder(node: Pick<KBNode, 'root' | 'project'>): string {
  return isFlatRoot(node.root) || !node.project ? rootWord(node.root) : node.project;
}

export function typeWord(type: string): string {
  const words = knowledgeCopy.type as Record<string, string>;
  return type in words && type !== 'other' && type !== 'unknown' ? words[type]! : knowledgeCopy.type.unknown;
}

export function categoryWord(category: KBCategory): string {
  return knowledgeCopy.type[category];
}

// --- Filters ------------------------------------------------------------------------------

export interface KBFilter {
  scope: Scope;
  categories: KBCategory[];
  folders: FolderKey[];
  topics: string[];
  /** Only the fiches with a picture or a video. */
  withMedia: boolean;
  showExpired: boolean;
}

export const EMPTY_FILTER: KBFilter = { scope: 'all', categories: [], folders: [], topics: [], withMedia: false, showExpired: false };

/** The filter button's badge: what only the filters show (the space is in the toolbar). */
export function activeFilterCount(filter: KBFilter): number {
  return filter.categories.length + filter.folders.length + filter.topics.length + (filter.withMedia ? 1 : 0) + (filter.showExpired ? 1 : 0);
}

export function hasMedia(node: Pick<KBNode, 'media'>): boolean {
  return (node.media?.length ?? 0) > 0;
}

export function matchesFilter(node: KBNode, filter: KBFilter): boolean {
  if (filter.scope !== 'all' && node.space !== filter.scope) return false;
  if (node.expired && !filter.showExpired) return false;
  if (filter.withMedia && !hasMedia(node)) return false;
  if (filter.categories.length > 0 && !filter.categories.includes(categoryOf(node.type))) return false;
  if (filter.folders.length > 0 && !filter.folders.includes(folderKey(node))) return false;
  if (filter.topics.length > 0 && !node.topics.some((topic) => filter.topics.includes(topic))) return false;
  return true;
}

export function toggled<T>(list: readonly T[], value: T): T[] {
  return list.includes(value) ? list.filter((item) => item !== value) : [...list, value];
}

// --- Local search -------------------------------------------------------------------------

/** Accents, case and width ignored. */
export function fold(text: string): string {
  return text.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase();
}

/** Every word must appear in the title, the id, a topic or the folder (DESIGN §7.12.9). */
export class TextMatch {
  readonly words: string[];

  constructor(query: string) {
    this.words = query
      .split(/\s+/)
      .map(fold)
      .filter((word) => word.length > 0);
  }

  get isEmpty(): boolean {
    return this.words.length === 0;
  }

  static haystack(node: KBNode): string {
    return fold([node.title, node.id.replace(/-/g, ' '), node.id, node.folder, node.project, ...node.topics].join(' '));
  }

  matches(node: KBNode): boolean {
    if (this.isEmpty) return true;
    const haystack = TextMatch.haystack(node);
    return this.words.every((word) => haystack.includes(word));
  }

  /** Title prefix first, then title words, then the rest; heavier fiches first. */
  rank(node: KBNode): number {
    const title = fold(node.title);
    let score = node.weight;
    const first = this.words[0];
    if (first && title.startsWith(first)) score += 3;
    score += this.words.filter((word) => title.includes(word)).length;
    return score;
  }
}

// --- The graph ----------------------------------------------------------------------------

export interface GroupSummary {
  id: string;
  cluster: KBCluster;
  members: number[];
  topTopics: string[];
}

export interface SourceGroups {
  source: FolderKey;
  members: number[];
  /** Largest first, the source's fiches in no group (`group: null`) last. */
  subGroups: { group: GroupSummary | null; members: number[] }[];
}

export type Relation = 'cites' | 'citedBy' | 'both' | 'similar';

export interface Neighbour {
  index: number;
  relation: Relation;
  score?: number;
}

export type SortMode = 'byGroup' | 'byFolder' | 'byType' | 'mostLinked' | 'newest';
export const SORTS: SortMode[] = ['byGroup', 'byFolder', 'byType', 'mostLinked', 'newest'];

export interface ListSection {
  id: string;
  title: string | null;
  nodes: number[];
}

export interface Vec3 {
  x: number;
  y: number;
  z: number;
}

/** One Intl object per locale and kind, made at first use: the language can change at run time. */
const formats = new Map<string, Intl.Collator | Intl.NumberFormat | Intl.DateTimeFormat>();

function format<T extends Intl.Collator | Intl.NumberFormat | Intl.DateTimeFormat>(kind: string, make: (tag: string) => T): T {
  const tag = locale();
  const key = `${kind}:${tag}`;
  let value = formats.get(key) as T | undefined;
  if (!value) {
    value = make(tag);
    formats.set(key, value);
  }
  return value;
}

const collator = () => format('collator', (tag) => new Intl.Collator(tag, { sensitivity: 'base', numeric: true }));

export class KnowledgeGraph {
  readonly graph: KBGraph;
  readonly nodes: KBNode[];
  readonly positions: Vec3[];
  /** False while the server's layout is building (`pos` is null): Liste works, the map waits. */
  readonly hasLayout: boolean;
  /** The 95th percentile of the radii: "the map's radius". */
  readonly mapRadius: number;
  readonly outLinks: number[][];
  readonly inLinks: number[][];
  /** Best first. */
  readonly similar: { index: number; score: number }[][];
  /** Explicit links as index pairs, each valid one once. */
  readonly linkPairs: [number, number][];
  /** Proches as index pairs. */
  readonly similarPairs: [number, number, number][];
  readonly groups: GroupSummary[];
  private readonly indexById = new Map<string, number>();
  private readonly groupIndex = new Map<string, number>();

  constructor(graph: KBGraph) {
    this.graph = graph;
    this.nodes = graph.nodes;
    const count = graph.nodes.length;
    this.hasLayout = count > 0 && graph.layout.status !== 'building' && graph.nodes.every((node) => node.pos !== null);
    this.positions = graph.nodes.map((node) => (node.pos ? { x: node.pos[0], y: node.pos[1], z: node.pos[2] } : { x: 0, y: 0, z: 0 }));
    graph.nodes.forEach((node, i) => {
      if (!this.indexById.has(node.id)) this.indexById.set(node.id, i);
    });

    const valid = (i: number) => Number.isInteger(i) && i >= 0 && i < count;
    this.outLinks = Array.from({ length: count }, () => []);
    this.inLinks = Array.from({ length: count }, () => []);
    this.linkPairs = [];
    for (const [from, to] of graph.links) {
      if (!valid(from) || !valid(to) || from === to) continue;
      this.outLinks[from]!.push(to);
      this.inLinks[to]!.push(from);
      this.linkPairs.push([from, to]);
    }
    const near: { index: number; score: number }[][] = Array.from({ length: count }, () => []);
    this.similarPairs = [];
    for (const [a, b, score] of graph.similar) {
      if (!valid(a) || !valid(b) || a === b) continue;
      near[a]!.push({ index: b, score });
      near[b]!.push({ index: a, score });
      this.similarPairs.push([a, b, score]);
    }
    this.similar = near.map((list) => list.sort((x, y) => y.score - x.score));

    const radii = this.positions.map((p) => Math.hypot(p.x, p.y, p.z)).sort((a, b) => a - b);
    this.mapRadius = radii.length === 0 ? 1 : Math.max(radii[Math.min(radii.length - 1, Math.floor(radii.length * 0.95))]!, 0.2);

    const members = new Map<string, number[]>();
    graph.nodes.forEach((node, i) => {
      if (node.cluster) members.set(node.cluster, [...(members.get(node.cluster) ?? []), i]);
    });
    const summaries: GroupSummary[] = [];
    for (const cluster of graph.clusters) {
      const list = members.get(cluster.id) ?? [];
      if (list.length === 0) continue;
      const topicCounts = new Map<string, number>();
      for (const i of list) for (const topic of graph.nodes[i]!.topics) topicCounts.set(topic, (topicCounts.get(topic) ?? 0) + 1);
      const byCount = [...topicCounts.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1)).map(([topic]) => topic);
      const top = [...new Set([...cluster.topics, ...byCount])].slice(0, 3);
      summaries.push({ id: cluster.id, cluster, members: list, topTopics: top });
    }
    this.groups = summaries.sort((a, b) => b.members.length - a.members.length);
    this.groups.forEach((group, i) => this.groupIndex.set(group.id, i));
  }

  get count(): number {
    return this.nodes.length;
  }

  get isEmpty(): boolean {
    return this.nodes.length === 0;
  }

  get rev(): string {
    return this.graph.rev;
  }

  indexOf(id: string): number | undefined {
    return this.indexById.get(id);
  }

  node(id: string): KBNode | undefined {
    const i = this.indexById.get(id);
    return i === undefined ? undefined : this.nodes[i];
  }

  group(id: string | null | undefined): GroupSummary | undefined {
    if (!id) return undefined;
    const i = this.groupIndex.get(id);
    return i === undefined ? undefined : this.groups[i];
  }

  /** The group's place in `groups`, largest first: its colour in colour-by-group. */
  groupRank(id: string | null | undefined): number {
    if (!id) return -1;
    return this.groupIndex.get(id) ?? -1;
  }

  linkCount(i: number): number {
    return new Set([...this.outLinks[i]!, ...this.inLinks[i]!]).size;
  }

  /** Links first (cited, then citing), then proches by score: the order of `]` and `[`. */
  neighbours(i: number): Neighbour[] {
    const result: Neighbour[] = [];
    const seen = new Set<number>([i]);
    const outs = new Set(this.outLinks[i]);
    const ins = new Set(this.inLinks[i]);
    for (const j of [...this.outLinks[i]!, ...this.inLinks[i]!]) {
      if (seen.has(j)) continue;
      seen.add(j);
      result.push({ index: j, relation: outs.has(j) && ins.has(j) ? 'both' : outs.has(j) ? 'cites' : 'citedBy' });
    }
    for (const pair of this.similar[i]!) {
      if (seen.has(pair.index)) continue;
      seen.add(pair.index);
      result.push({ index: pair.index, relation: 'similar', score: pair.score });
    }
    return result;
  }

  matching(filter: KBFilter, text: TextMatch = new TextMatch('')): number[] {
    const result: number[] = [];
    this.nodes.forEach((node, i) => {
      if (matchesFilter(node, filter) && text.matches(node)) result.push(i);
    });
    return result;
  }

  /** Liste: the matching fiches in sections, in the chosen order (DESIGN §7.12.8). */
  sections(indices: number[], sort: SortMode): ListSection[] {
    const titles = collator();
    const byTitle = (a: number, b: number) => titles.compare(this.nodes[a]!.title, this.nodes[b]!.title);
    switch (sort) {
      case 'byGroup': {
        const buckets = new Map<string, number[]>();
        const loose: number[] = [];
        for (const i of indices) {
          const cluster = this.nodes[i]!.cluster;
          if (cluster && this.group(cluster)) buckets.set(cluster, [...(buckets.get(cluster) ?? []), i]);
          else loose.push(i);
        }
        const sections: ListSection[] = [];
        for (const group of this.groups) {
          const list = buckets.get(group.id);
          if (!list?.length) continue;
          list.sort((a, b) => this.nodes[b]!.weight - this.nodes[a]!.weight || byTitle(a, b));
          sections.push({ id: `g:${group.id}`, title: group.cluster.label, nodes: list });
        }
        if (loose.length > 0) sections.push({ id: 'g:-', title: knowledgeCopy.section.ungrouped, nodes: loose.sort(byTitle) });
        return sections;
      }
      case 'byFolder': {
        const buckets = new Map<FolderKey, number[]>();
        for (const i of indices) {
          const key = folderKey(this.nodes[i]!);
          buckets.set(key, [...(buckets.get(key) ?? []), i]);
        }
        return [...buckets.keys()]
          .sort(compareFolders)
          .map((key) => ({ id: `f:${key}`, title: folderWord(key), nodes: buckets.get(key)!.sort(byTitle) }));
      }
      case 'byType': {
        const buckets = new Map<KBCategory, number[]>();
        for (const i of indices) {
          const category = categoryOf(this.nodes[i]!.type);
          buckets.set(category, [...(buckets.get(category) ?? []), i]);
        }
        return CATEGORIES.filter((category) => buckets.has(category)).map((category) => ({
          id: `t:${category}`,
          title: categoryWord(category),
          nodes: buckets.get(category)!.sort(byTitle),
        }));
      }
      case 'mostLinked': {
        const sorted = [...indices].sort(
          (a, b) => this.linkCount(b) - this.linkCount(a) || this.nodes[b]!.weight - this.nodes[a]!.weight,
        );
        return sorted.length ? [{ id: 'all', title: knowledgeCopy.section.all, nodes: sorted }] : [];
      }
      case 'newest': {
        const sorted = [...indices].sort((a, b) => {
          const ca = this.nodes[a]!.created ?? '';
          const cb = this.nodes[b]!.created ?? '';
          return ca === cb ? byTitle(a, b) : ca < cb ? 1 : -1;
        });
        return sorted.length ? [{ id: 'all', title: knowledgeCopy.section.all, nodes: sorted }] : [];
      }
    }
  }

  /** The Type chips with their counts, over the fiches of the scope. */
  categoryCounts(scope: Scope, showExpired: boolean): Map<KBCategory, number> {
    const counts = new Map<KBCategory, number>();
    for (const node of this.nodes) {
      if ((scope === 'all' || node.space === scope) && (showExpired || !node.expired)) {
        const category = categoryOf(node.type);
        counts.set(category, (counts.get(category) ?? 0) + 1);
      }
    }
    return counts;
  }

  /** The folders of the Dossier filter with their counts, in root order. */
  folderCounts(): { folder: FolderKey; count: number }[] {
    const counts = new Map<FolderKey, number>();
    for (const node of this.nodes) counts.set(folderKey(node), (counts.get(folderKey(node)) ?? 0) + 1);
    return [...counts.keys()].sort(compareFolders).map((folder) => ({ folder, count: counts.get(folder)! }));
  }

  /**
   * "Groupes · Par source": every source with fiches passing `filter`, the assistant and Connaissances
   * first, then the largest. The folder filter is left out, so choosing a source never empties
   * the others. Inside a source its groups go largest first, the ungrouped fiches last.
   */
  sourceGroups(filter: KBFilter): SourceGroups[] {
    const buckets = new Map<FolderKey, number[]>();
    for (const i of this.matching({ ...filter, folders: [] })) {
      const key = folderKey(this.nodes[i]!);
      buckets.set(key, [...(buckets.get(key) ?? []), i]);
    }
    const sources: SourceGroups[] = [...buckets.entries()].map(([source, members]) => {
      const byGroup = new Map<string, number[]>();
      const loose: number[] = [];
      for (const i of members) {
        const id = this.nodes[i]!.cluster;
        if (id && this.group(id)) byGroup.set(id, [...(byGroup.get(id) ?? []), i]);
        else loose.push(i);
      }
      const subGroups: SourceGroups['subGroups'] = [...byGroup.entries()]
        .map(([id, list]) => ({ group: this.group(id) ?? null, members: list }))
        .sort((a, b) => b.members.length - a.members.length || this.groupRank(a.group?.id) - this.groupRank(b.group?.id));
      if (loose.length > 0) subGroups.push({ group: null, members: loose });
      return { source, members, subGroups };
    });
    const rank = (key: FolderKey) => {
      const { root } = parseFolderKey(key);
      return root === 'assistant' ? 0 : root === 'knowledge' ? 1 : 2;
    };
    return sources.sort(
      (a, b) => rank(a.source) - rank(b.source) || b.members.length - a.members.length || compareFolders(a.source, b.source),
    );
  }

  /** The 20 most used topics. */
  topTopics(limit = 20): { topic: string; count: number }[] {
    const counts = new Map<string, number>();
    for (const node of this.nodes) for (const topic of node.topics) counts.set(topic, (counts.get(topic) ?? 0) + 1);
    return [...counts.entries()]
      .sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))
      .slice(0, limit)
      .map(([topic, count]) => ({ topic, count }));
  }

  /** Ids of the fiches new compared with `older`: the "3 nouvelles fiches" toast. */
  newIds(older: KnowledgeGraph | null | undefined): string[] {
    if (!older) return [];
    return this.nodes.map((node) => node.id).filter((id) => older.indexOf(id) === undefined);
  }
}

// --- Words about a fiche ------------------------------------------------------------------

export function closeness(score: number): string {
  if (score >= 0.75) return knowledgeCopy.closeness.veryClose;
  if (score >= 0.65) return knowledgeCopy.closeness.close;
  return knowledgeCopy.closeness.near;
}

export function relationWord(relation: Relation, score?: number): string {
  switch (relation) {
    case 'cites':
      return knowledgeCopy.relation.cites;
    case 'citedBy':
      return knowledgeCopy.relation.citedBy;
    case 'both':
      return knowledgeCopy.relation.both;
    case 'similar':
      return closeness(score ?? 0);
  }
}

/** "0,72". */
export function scoreText(score: number): string {
  return format('score', (tag) => new Intl.NumberFormat(tag, { minimumFractionDigits: 2, maximumFractionDigits: 2 })).format(score);
}

function dayDate(day: string | null | undefined): Date | null {
  if (!day) return null;
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  if (!match) return null;
  return new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]), 12));
}

/** "2 mars 2026" from "2026-03-02". */
export function longDay(day: string | null | undefined): string | null {
  const date = dayDate(day);
  if (!date) return null;
  return format('long', (tag) => new Intl.DateTimeFormat(tag, { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' })).format(date);
}

/** "1 janv. 2027". */
export function shortDay(day: string | null | undefined): string | null {
  const date = dayDate(day);
  if (!date) return null;
  return format('short', (tag) => new Intl.DateTimeFormat(tag, { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })).format(date);
}

/** Days from `day` to `now`, or null without a date. */
export function ageInDays(day: string | null | undefined, now: Date): number | null {
  const date = dayDate(day);
  return date ? Math.max(0, Math.floor((now.getTime() - date.getTime()) / 86_400_000)) : null;
}

/** "session", "PR acme/widgets#12", "curation"; null for the person's own notes. */
export function sourceWord(source: string | null | undefined): string | null {
  if (!source || source === 'user') return null;
  const words = knowledgeCopy.fiche.source;
  if (source === 'session' || source.startsWith('session:')) return words.session;
  if (source.startsWith('pr:')) return words.pr(source.slice(3));
  if (source === 'curator') return words.curator;
  if (source === 'mail') return words.mail;
  if (source === 'web') return words.web;
  return source;
}

/** "Acme deploys only on Tuesdays, décision, Pro, 2 liens, 4 proches, créée le 2 mars 2026." */
/** "avec image et vidéo". */
export function mediaWord(kinds: readonly KBMediaKind[]): string {
  const copy = knowledgeCopy.media;
  if (kinds.includes('image') && kinds.includes('video')) return copy.withBoth;
  return kinds.includes('video') ? copy.withVideo : copy.withImage;
}

/** "3,2 Mo". */
export function megabytes(bytes: number): string {
  const value = Math.max(bytes / (1024 * 1024), 0.1);
  return format(
    'megabytes',
    (tag) => new Intl.NumberFormat(tag, { style: 'unit', unit: 'megabyte', unitDisplay: 'short', maximumFractionDigits: 1 }),
  ).format(value);
}

export function rowAccessibility(node: KBNode, links: number, similar: number): string {
  const parts = [
    node.title,
    typeWord(node.type).toLocaleLowerCase(locale()),
    commonCopy.space[node.space],
    knowledgeCopy.count.links(links),
    knowledgeCopy.count.similar(similar),
  ];
  const created = longDay(node.created);
  if (created) parts.push(knowledgeCopy.row.created(created));
  if (node.media?.length) parts.push(mediaWord(node.media));
  if (node.expired) parts.push(knowledgeCopy.row.expired);
  return `${parts.join(', ')}.`;
}
