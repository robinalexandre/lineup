import { describe, expect, it } from 'vitest';
import { findRanges, parseBlocks, parseInline } from './Markdown';
import {
  dayTitle,
  formatDuration,
  groupByDay,
  highlightRuns,
  liveWaitLine,
  parseQuery,
  plainSnippet,
  queryFilter,
  resumeCommand,
  sessionContext,
  sessionTitle,
  spanText,
  splitSecrets,
  toolSummary,
} from './model';
import { sessionFixtures } from './testFixtures';
import { mergePage } from './transcriptLoader';
import { syntheticMessage } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const NB = ' ';

describe('Sessions model', () => {
  it('offers the resume command for a session UUID only', () => {
    expect(resumeCommand('3F2A9C1E-7B4D-4C2A-9E51-0A8B6C1D2E3F')).toBe('claude --resume 3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f');
    expect(resumeCommand('3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3')).toBeNull();
    expect(resumeCommand('3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f; rm -rf ~')).toBeNull();
    expect(resumeCommand('agent-a7c1')).toBeNull();
    expect(resumeCommand('')).toBeNull();
  });

  it('puts « cd <folder> && » before the resume command when the folder is known', () => {
    const id = '3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f';
    expect(resumeCommand(id, '/Users/me/dev/widgets')).toBe(`cd '/Users/me/dev/widgets' && claude --resume ${id}`);
    expect(resumeCommand(id, "/home/me/it's here")).toBe(`cd '/home/me/it'\\''s here' && claude --resume ${id}`);
    expect(resumeCommand(id, 'C:\\Users\\me\\dev\\widgets')).toBe(`cd "C:\\Users\\me\\dev\\widgets" && claude --resume ${id}`);
    expect(resumeCommand(id, 'D:/work/my app')).toBe(`cd "D:/work/my app" && claude --resume ${id}`);
    expect(resumeCommand(id, null)).toBe(`claude --resume ${id}`);
    expect(resumeCommand(id, '  ')).toBe(`claude --resume ${id}`);
    expect(resumeCommand('agent-a7c1', '/tmp')).toBeNull();
  });

  it('titles a session by its title, its last prompt, then its place', () => {
    const [noTitle, titled] = sessionFixtures.sessions.sessions;
    expect(sessionTitle(titled!)).toBe('Fix the statement importer dates');
    expect(sessionTitle(noTitle!)).toBe('shop-api');
    expect(sessionTitle({ ...noTitle!, repo: null })).toBe('Session sans titre');
  });

  it('says why a terminal session waits, and that it is answered there', () => {
    const session = sessionFixtures.sessions.sessions[0]!;
    const live = { state: 'needs_you', reason: 'permission', tool: 'Bash', at: '2026-11-26T14:30:00Z', since: '2026-11-26T14:30:00Z' };
    expect(liveWaitLine({ ...session, live })).toBe('Attend ton accord · Bash · Réponds dans le terminal');
    expect(liveWaitLine({ ...session, live: { ...live, reason: null, tool: null } })).toBe('Attend ta réponse · Réponds dans le terminal');
    expect(liveWaitLine({ ...session, live: { ...live, reason: 'later_reason', tool: null } })).toBe(
      'Attend ta réponse · Réponds dans le terminal',
    );
    expect(liveWaitLine({ ...session, live: { ...live, state: 'working' } })).toBeNull();
    expect(liveWaitLine({ ...session, live: null })).toBeNull();
    expect(liveWaitLine(session)).toBeNull();
  });

  it('reads the context as repo@worktree · branch · machine', () => {
    const lineup = sessionFixtures.sessions.sessions[2]!;
    expect(sessionContext(lineup).map((part) => part.text)).toEqual(['lineup@hub-app', 'feat/hub/native-app', 'mac']);
  });

  it('ends the context with where a coder session stands', () => {
    const job = { ...sessionFixtures.sessions.sessions[2]!, machine: 'coder', state: 'waiting' as const };
    expect(sessionContext(job).map((part) => part.text)).toEqual([
      'lineup@hub-app',
      'feat/hub/native-app',
      'coder',
      'attend ta réponse',
    ]);
    expect(sessionContext({ ...job, state: null }).map((part) => part.text)).toHaveLength(3);
  });

  it('groups sessions by day, newest first', () => {
    const groups = groupByDay(sessionFixtures.sessions.sessions);
    expect(groups.map((group) => dayTitle(group.day, NOW))).toEqual([
      'Aujourd’hui',
      'Hier',
      'Mardi 24 novembre',
      'Lundi 23 novembre',
      'Dimanche 22 novembre',
    ]);
    expect(groups[0]!.sessions).toHaveLength(3);
  });

  it('writes spans and durations as the native app does', () => {
    expect(spanText(new Date('2026-11-26T13:02:00Z'), new Date('2026-11-26T13:24:12Z'), NOW)).toBe('26 nov., 14:02 – 14:24');
    expect(formatDuration(312)).toBe(`5${NB}min 12`);
    expect(formatDuration(45)).toBe(`45${NB}s`);
    expect(formatDuration(7500)).toBe(`2${NB}h 05`);
    expect(formatDuration(3600)).toBe(`1${NB}h`);
  });

  it('turns the server’s « » marks into highlighted runs, never shown', () => {
    expect(highlightRuns('Check the other «importers» for the «same» bug.')).toEqual([
      { text: 'Check the other ' },
      { text: 'importers', match: true },
      { text: ' for the ' },
      { text: 'same', match: true },
      { text: ' bug.' },
    ]);
    expect(plainSnippet('Run **`npm test`** and *see*')).toBe('Run npm test and see');
  });

  it('shows a redacted secret as « secret masqué »', () => {
    expect(splitSecrets('token=[secret] ok')).toEqual([{ text: 'token=' }, { text: 'secret masqué', secret: true }, { text: ' ok' }]);
  });

  it('reads the search tokens, and keeps a date token that is not a date as a word', () => {
    const query = parseQuery('importer repo:widgets branche:fix/x sur:MAC avant:2026-11-01 après:2026-10-01 avant:hier');
    expect(query).toMatchObject({ text: 'importer avant:hier', repo: 'widgets', branch: 'fix/x', machine: 'mac' });
    expect(queryFilter(query, 'interactive')).toMatchObject({ from: '2026-10-02', to: '2026-10-31' });
  });

  it('sums a turn of tools, most used first', () => {
    const tools = sessionFixtures.messages.messages[3]!;
    expect(toolSummary(tools)).toBe('5 outils · Edit 2 · Bash 2 · plugin_engineering_atlassian · complete_authentication 1');
  });

  it('joins pages at the window’s edges and refuses one that lies apart', () => {
    const page = (from: number, to: number) => Array.from({ length: to - from + 1 }, (_, i) => syntheticMessage(from + i));
    const window = page(100, 199);
    expect(mergePage(window, page(200, 299))!.map((m) => m.index)).toEqual([...Array(200).keys()].map((i) => i + 100));
    expect(mergePage(window, page(0, 99))![0]!.index).toBe(0);
    expect(mergePage(window, page(150, 249))).toHaveLength(150);
    expect(mergePage(window, page(400, 499))).toBeNull();
  });
});

describe('Transcript markdown', () => {
  it('reads fenced code, lists, quotes and inline styles', () => {
    const blocks = parseBlocks('Intro `code`\n\n```python\nx = 1\n```\n\n- un\n- deux\n\n> cité');
    expect(blocks.map((block) => block.kind)).toEqual(['paragraph', 'code', 'list', 'quote']);
    expect(blocks[1]).toEqual({ kind: 'code', lang: 'python', text: 'x = 1' });
    expect(parseInline('a **b** *c* `d` [e](https://x.y)').map((part) => [part.kind, part.text])).toEqual([
      ['text', 'a '],
      ['strong', 'b'],
      ['text', ' '],
      ['em', 'c'],
      ['text', ' '],
      ['code', 'd'],
      ['text', ' '],
      // A link stays plain text, its address shown, never followed.
      ['text', 'e (https://x.y)'],
    ]);
  });

  it('finds words whatever their accents and case', () => {
    expect(findRanges('Les relevés importés', 'importes')).toEqual([[12, 20]]);
    expect(findRanges('Éé', 'ee')).toEqual([[0, 2]]);
  });
});
