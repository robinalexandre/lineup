import { describe, expect, it } from 'vitest';
import { ageBucket, legend, nodeColors, FALLBACK_THEME } from './colors';
import { readDisplay, DEFAULT_DISPLAY } from './display';
import {
  EMPTY_FILTER,
  KnowledgeGraph,
  TextMatch,
  activeFilterCount,
  categoryOf,
  folderKey,
  folderWord,
  longDay,
  matchesFilter,
  relationWord,
  rowAccessibility,
  scoreText,
  shortDay,
  sourceWord,
  type KBFilter,
} from './model';
import { graphFixture, withAssistantFacts } from './testing';

const graph = () => new KnowledgeGraph(graphFixture().graph);
const filter = (change: Partial<KBFilter> = {}): KBFilter => ({ ...EMPTY_FILTER, ...change });

describe('the graph', () => {
  it('maps the answer: nodes, positions, links, proches, groups', () => {
    const g = graph();
    expect(g.count).toBe(262);
    expect(g.hasLayout).toBe(true);
    expect(g.positions[0]).toEqual({ x: 0.6848, y: 0.1822, z: -0.2571 });
    expect(g.linkPairs.length).toBe(325);
    expect(g.similarPairs.length).toBe(348);
    expect(g.groups.map((group) => group.members.length)).toEqual([...g.groups.map((group) => group.members.length)].sort((a, b) => b - a));
    expect(g.groups).toHaveLength(11);
    expect(g.mapRadius).toBeGreaterThan(0.5);
    expect(g.mapRadius).toBeLessThan(1.6);
    expect(g.indexOf('acme-deploy-window')).toBe(0);
    expect(g.node('nope')).toBeUndefined();
  });

  it('drops pairs that name no node, the same node twice, or repeats nothing', () => {
    const response = graphFixture();
    response.graph.links.push([0, 9999], [-1, 2], [3, 3]);
    response.graph.similar.push([0, 9999, 0.9]);
    const g = new KnowledgeGraph(response.graph);
    expect(g.linkPairs.length).toBe(325);
    expect(g.similarPairs.length).toBe(348);
  });

  it('waits for the layout while kb builds it', () => {
    const response = graphFixture();
    response.graph.layout.status = 'building';
    for (const node of response.graph.nodes) node.pos = null;
    const g = new KnowledgeGraph(response.graph);
    expect(g.hasLayout).toBe(false);
    expect(g.count).toBe(262);
  });

  it('lists a fiche’s neighbours links first, then proches by score', () => {
    const g = graph();
    const i = g.indexOf('acme-deploy-window')!;
    const neighbours = g.neighbours(i);
    const firstSimilar = neighbours.findIndex((n) => n.relation === 'similar');
    expect(neighbours.slice(0, firstSimilar === -1 ? undefined : firstSimilar).every((n) => n.relation !== 'similar')).toBe(true);
    const scores = neighbours.filter((n) => n.relation === 'similar').map((n) => n.score!);
    expect(scores).toEqual([...scores].sort((a, b) => b - a));
    expect(new Set(neighbours.map((n) => n.index)).size).toBe(neighbours.length);
  });

  it('says how two fiches relate, in French', () => {
    expect(relationWord('cites')).toBe('cite');
    expect(relationWord('citedBy')).toBe('citée par');
    expect(relationWord('similar', 0.8)).toBe('Très proche');
    expect(relationWord('similar', 0.7)).toBe('Proche');
    expect(relationWord('similar', 0.6)).toBe('Voisine');
    expect(scoreText(0.63)).toBe('0,63');
  });

  it('counts the new fiches of a new revision', () => {
    const older = graph();
    const response = graphFixture();
    response.graph.rev = 'next';
    response.graph.nodes.push({ ...response.graph.nodes[0]!, id: 'brand-new-fiche' });
    expect(new KnowledgeGraph(response.graph).newIds(older)).toEqual(['brand-new-fiche']);
  });
});

describe('filters', () => {
  const g = graph();
  const node = g.node('acme-deploy-window')!;

  it('follow the scope, and hide expired fiches unless asked', () => {
    expect(matchesFilter(node, filter({ scope: 'pro' }))).toBe(true);
    expect(matchesFilter(node, filter({ scope: 'perso' }))).toBe(false);
    const expired = g.nodes.find((n) => n.expired)!;
    expect(matchesFilter(expired, filter())).toBe(false);
    expect(matchesFilter(expired, filter({ showExpired: true }))).toBe(true);
    expect(g.matching(filter()).length).toBe(262 - 8);
    expect(g.matching(filter({ showExpired: true })).length).toBe(262);
  });

  it('match types by their map category, folders by root and project, topics by any', () => {
    expect(categoryOf('howto')).toBe('other');
    expect(matchesFilter(node, filter({ categories: ['decision'] }))).toBe(true);
    expect(matchesFilter(node, filter({ categories: ['fact'] }))).toBe(false);
    expect(folderKey(node)).toBe('memory-repos/widgets');
    expect(matchesFilter(node, filter({ folders: ['memory-repos/widgets'] }))).toBe(true);
    expect(matchesFilter(node, filter({ folders: ['knowledge/'] }))).toBe(false);
    expect(matchesFilter(node, filter({ topics: ['security', 'release'] }))).toBe(true);
    expect(matchesFilter(node, filter({ topics: ['security'] }))).toBe(false);
    expect(activeFilterCount(filter({ categories: ['fact'], topics: ['a', 'b'], showExpired: true, scope: 'pro' }))).toBe(4);
  });

  it('keep only the fiches with a picture or a video, none on a server that says nothing of them', () => {
    expect(g.matching(filter({ withMedia: true }))).toEqual([]);
    const response = graphFixture();
    response.graph.nodes[0]!.media = ['image'];
    response.graph.nodes[1]!.media = [];
    expect(new KnowledgeGraph(response.graph).matching(filter({ withMedia: true }))).toEqual([0]);
    expect(activeFilterCount(filter({ withMedia: true }))).toBe(1);
    expect(rowAccessibility(response.graph.nodes[0]!, 1, 0)).toMatch(/, avec image\.$/);
  });

  it('count types over the scope, folders in root order, the 20 most used topics', () => {
    const counts = g.categoryCounts('all', false);
    expect([...counts.values()].reduce((a, b) => a + b, 0)).toBe(254);
    const folders = g.folderCounts().map((f) => f.folder);
    expect(folders[0]).toBe('knowledge/');
    expect(folders[1]).toBe('memory/');
    expect(folderWord('memory-repos/widgets')).toBe('Dépôts › widgets');
    expect(folderWord('knowledge/')).toBe('Connaissances');
    const topics = g.topTopics();
    expect(topics).toHaveLength(20);
    expect(topics[0]).toEqual({ topic: 'security', count: 41 });
  });

  it('search every word in the title, id, topics and folder, accents and case aside', () => {
    const match = new TextMatch('ACME  tuesdays');
    expect(match.words).toEqual(['acme', 'tuesdays']);
    expect(match.matches(node)).toBe(true);
    expect(new TextMatch('widgets release').matches(node)).toBe(true);
    expect(new TextMatch('décision').matches({ ...node, title: 'Une decision' })).toBe(true);
    expect(new TextMatch('acme nowhere').matches(node)).toBe(false);
    expect(new TextMatch('acme').rank(node)).toBeGreaterThan(new TextMatch('tuesdays').rank(node));
  });
});

describe('groups by source', () => {
  it('puts Sam and Connaissances first, then the largest sources, with their groups inside', () => {
    const g = new KnowledgeGraph(withAssistantFacts(graphFixture(), 3).graph);
    const sources = g.sourceGroups(filter());
    expect(sources.map((s) => s.source).slice(0, 2)).toEqual(['assistant/', 'knowledge/']);
    const rest = sources.slice(2).map((s) => s.members.length);
    expect(rest).toEqual([...rest].sort((a, b) => b - a));
    expect(folderWord('assistant/')).toBe('Sam');
    for (const source of sources) {
      const total = source.subGroups.reduce((sum, sub) => sum + sub.members.length, 0);
      expect(total).toBe(source.members.length);
      const grouped = source.subGroups.filter((sub) => sub.group !== null).map((sub) => sub.members.length);
      expect(grouped).toEqual([...grouped].sort((a, b) => b - a));
      const loose = source.subGroups.findIndex((sub) => sub.group === null);
      expect(loose === -1 || loose === source.subGroups.length - 1).toBe(true);
    }
  });

  it('ignores the Dossier filter, so choosing a source keeps the others listed', () => {
    const g = graph();
    const all = g.sourceGroups(filter());
    const one = g.sourceGroups(filter({ folders: ['knowledge/'] }));
    expect(one.map((s) => s.source)).toEqual(all.map((s) => s.source));
  });

  it('follows the space and the other filters', () => {
    const g = graph();
    const perso = g.sourceGroups(filter({ scope: 'perso' }));
    const count = perso.reduce((sum, s) => sum + s.members.length, 0);
    expect(count).toBe(g.matching(filter({ scope: 'perso' })).length);
  });
});

describe('Liste sections', () => {
  const g = graph();
  const indices = g.matching(filter());

  it('by group: largest group first, heaviest fiche first, the ungrouped last', () => {
    const sections = g.sections(indices, 'byGroup');
    expect(sections[0]!.title).toBe(g.groups[0]!.cluster.label);
    const weights = sections[0]!.nodes.map((i) => g.nodes[i]!.weight);
    expect(weights).toEqual([...weights].sort((a, b) => b - a));
    expect(sections.reduce((sum, s) => sum + s.nodes.length, 0)).toBe(indices.length);
  });

  it('by folder, by type, most linked, newest', () => {
    expect(g.sections(indices, 'byFolder')[0]!.title).toBe('Connaissances');
    expect(g.sections(indices, 'byType').map((s) => s.title)).toEqual(['Projet', 'Retour', 'Fait', 'Référence', 'Décision', 'Autres']);
    const linked = g.sections(indices, 'mostLinked')[0]!.nodes.map((i) => g.linkCount(i));
    expect(linked).toEqual([...linked].sort((a, b) => b - a));
    const days = g.sections(indices, 'newest')[0]!.nodes.map((i) => g.nodes[i]!.created ?? '');
    expect(days).toEqual([...days].sort().reverse());
  });
});

describe('words of a fiche', () => {
  it('dates, origins and the row for screen readers', () => {
    expect(longDay('2026-03-02')).toBe('2 mars 2026');
    expect(shortDay('2027-01-01')).toBe('1 janv. 2027');
    expect(longDay(null)).toBeNull();
    expect(sourceWord('pr:acme/widgets#12')).toBe('PR acme/widgets#12');
    expect(sourceWord('session:abc')).toBe('session');
    expect(sourceWord('user')).toBeNull();
    const g = graph();
    expect(rowAccessibility(g.node('acme-deploy-window')!, 2, 4)).toBe(
      'Acme deploys only on Tuesdays, décision, Pro, 2 liens, 4 proches, créée le 1 février 2026.',
    );
  });
});

describe('colours', () => {
  const g = graph();

  it('by type, space, group and age, with a legend that counts what is shown', () => {
    expect(nodeColors(g, 'type', FALLBACK_THEME)[0]).toBe(FALLBACK_THEME.type.decision);
    expect(nodeColors(g, 'space', FALLBACK_THEME)[0]).toBe(FALLBACK_THEME.tint);
    const all = g.nodes.map((_, i) => i);
    const types = legend(g, 'type', FALLBACK_THEME, all);
    expect(types.map((e) => e.label)).toEqual(['Projet', 'Retour', 'Fait', 'Référence', 'Décision', 'Autres']);
    expect(types.reduce((sum, e) => sum + e.count, 0)).toBe(262);
    expect(legend(g, 'space', FALLBACK_THEME, all).map((e) => [e.label, e.count])).toEqual([
      ['Pro', 238],
      ['Perso', 24],
    ]);
    const groups = legend(g, 'group', FALLBACK_THEME, all);
    expect(groups[0]!.label).toBe(g.groups[0]!.cluster.label);
    expect(groups.reduce((sum, e) => sum + e.count, 0)).toBe(262);
    const now = new Date('2026-11-26T12:00:00Z');
    expect(ageBucket({ created: '2026-11-20' }, now)).toBe(0);
    expect(ageBucket({ created: '2026-07-01' }, now)).toBe(1);
    expect(ageBucket({ created: '2026-01-01' }, now)).toBe(2);
    expect(ageBucket({ created: '2024-01-01' }, now)).toBe(3);
    expect(ageBucket({ created: null }, now)).toBe(4);
  });
});

describe('remembered display', () => {
  it('reads what it wrote and falls back field by field', () => {
    expect(readDisplay(null)).toEqual(DEFAULT_DISPLAY);
    expect(readDisplay('{nope')).toEqual(DEFAULT_DISPLAY);
    const read = readDisplay(
      JSON.stringify({ colorMode: 'age', sort: 'nope', filter: { categories: ['fact', 'bogus'], topics: [1, 'ci'], showExpired: true } }),
    );
    expect(read.colorMode).toBe('age');
    expect(read.sort).toBe('byGroup');
    expect(read.filter).toEqual({ categories: ['fact'], folders: [], topics: ['ci'], withMedia: false, showExpired: true });
  });
});
