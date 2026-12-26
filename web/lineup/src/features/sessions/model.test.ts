import { describe, expect, it } from 'vitest';
import { findRanges, parseBlocks, parseInline } from './Markdown';
import type { SessionSummary } from '../../api/overview';
import type { SessionAgent } from '../../api/sessions';
import type { WorkStatus } from '../../shared/workStatus';
import {
  agentsLine,
  agentsSummary,
  agentsSummaryLine,
  agentTree,
  agentWorkStatus,
  claudeAppLink,
  formatDuration,
  groupByPlace,
  highlightRuns,
  liveWaitLine,
  answerLine,
  parseQuery,
  plainSnippet,
  queryFilter,
  resumeCommand,
  roleLabel,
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

describe('The Claude app link of a session under Remote Control', () => {
  it('is an https link on claude.ai, or nothing', () => {
    expect(claudeAppLink({ remote_control_url: 'https://claude.ai/code/session_01Fake' })).toBe(
      'https://claude.ai/code/session_01Fake',
    );
    expect(claudeAppLink({})).toBeNull();
    expect(claudeAppLink({ remote_control_url: null })).toBeNull();
    expect(claudeAppLink({ remote_control_url: 'http://claude.ai/code/x' })).toBeNull();
    expect(claudeAppLink({ remote_control_url: 'https://claude.ai.evil.example/code/x' })).toBeNull();
    expect(claudeAppLink({ remote_control_url: 'javascript:alert(1)' })).toBeNull();
    expect(claudeAppLink({ remote_control_url: 'not a link' })).toBeNull();
  });
});

describe('Sessions model', () => {
  it('offers the resume command for a session UUID only', () => {
    expect(resumeCommand('3F2A9C1E-7B4D-4C2A-9E51-0A8B6C1D2E3F')).toBe('claude --resume 3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f');
    expect(resumeCommand('3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3')).toBeNull();
    expect(resumeCommand('3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f; rm -rf ~')).toBeNull();
    expect(resumeCommand('agent-a7c1')).toBeNull();
    expect(resumeCommand('')).toBeNull();
  });

  it('resumes each agent’s session with its own command, by the id it knows', () => {
    const id = '3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f';
    const own = '0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';
    expect(resumeCommand(id, null, 'codex', own)).toBe(`codex resume ${own}`);
    expect(resumeCommand(id, null, 'gemini', own)).toBe(`gemini --resume ${own}`);
    expect(resumeCommand(id, null, 'copilot')).toBe(`copilot --resume=${id}`);
    expect(resumeCommand(id, null, 'opencode', own)).toBeNull();
    expect(roleLabel('assistant')).toBe('Claude');
    expect(roleLabel('assistant', false, 'gemini')).toBe('Gemini CLI');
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
    expect(liveWaitLine({ ...session, live })).toBe('Attend ton accord · Bash');
    expect(answerLine({ ...session, live })).toBe(`Réponds sur ${session.machine}`);
    expect(liveWaitLine({ ...session, live: { ...live, reason: null, tool: null } })).toBe('Attend ta réponse');
    expect(liveWaitLine({ ...session, live: { ...live, reason: 'later_reason', tool: null } })).toBe(
      'Attend ta réponse',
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

  it('leaves the place out of the context of a row under its group headers', () => {
    const job = { ...sessionFixtures.sessions.sessions[2]!, machine: 'coder', state: 'waiting' as const };
    expect(sessionContext(job, false).map((part) => part.text)).toEqual(['attend ta réponse']);
    expect(sessionContext({ ...job, state: null }, false)).toEqual([]);
  });

  describe('the list as computer › repo › worktree or branch', () => {
    const base = sessionFixtures.sessions.sessions[0]!;
    const make = (id: string, over: Partial<SessionSummary>): SessionSummary => ({
      ...base,
      id,
      machine: 'mac',
      repo: 'widgets',
      worktree: null,
      branch: 'main',
      state: null,
      live: null,
      pr_state: null,
      last_at: '2026-11-26T10:00:00Z',
      ...over,
    });
    const idle = () => 'idle' as const;

    it('nests the sessions and counts each computer’s', () => {
      const tree = groupByPlace(
        [
          make('a', { last_at: '2026-11-26T09:00:00Z' }),
          make('b', { last_at: '2026-11-26T11:00:00Z' }),
          make('c', { worktree: 'hub-app', branch: 'feat/x' }),
          make('d', { repo: null, branch: null }),
          make('e', { machine: 'windows', repo: 'shop-api' }),
        ],
        idle,
      );
      expect(tree.map((computer) => [computer.machine, computer.count])).toEqual([
        ['mac', 4],
        ['windows', 1],
      ]);
      const mac = tree[0]!;
      expect(mac.repos.map((repo) => repo.repo)).toEqual(['widgets', null]);
      const widgets = mac.repos[0]!;
      expect(widgets.branches.map((branch) => [branch.branch, branch.worktree, branch.sessions.map((s) => s.id)])).toEqual([
        ['main', null, ['b', 'a']],
        ['feat/x', 'hub-app', ['c']],
      ]);
    });

    it('keeps the same branch apart in two worktrees and in two computers', () => {
      const tree = groupByPlace(
        [make('a', { worktree: 'one' }), make('b', { worktree: 'two' }), make('c', { machine: 'windows' })],
        idle,
      );
      expect(tree[0]!.repos[0]!.branches.map((branch) => branch.worktree)).toEqual(['one', 'two']);
      expect(tree[1]!.repos[0]!.branches).toHaveLength(1);
    });

    it('puts the group holding the most urgent session first, ties by latest activity', () => {
      const states: Record<string, WorkStatus> = { waits: 'needsYou', cut: 'failed', runs: 'working', ended: 'done' };
      const tree = groupByPlace(
        [
          make('quiet', { machine: 'tower', last_at: '2026-11-26T13:00:00Z' }),
          make('runs', { machine: 'mac', repo: 'widgets', branch: 'feat/a', last_at: '2026-11-25T08:00:00Z' }),
          make('ended', { machine: 'mac', repo: 'widgets', branch: 'feat/b', last_at: '2026-11-26T12:00:00Z' }),
          make('recent', { machine: 'mac', repo: 'lineup', last_at: '2026-11-26T12:30:00Z' }),
          make('cut', { machine: 'windows', repo: 'shop-api', last_at: '2026-11-20T08:00:00Z' }),
          make('waits', { machine: 'coder', repo: 'shop-api', last_at: '2026-11-21T08:00:00Z' }),
        ],
        (session) => states[session.id] ?? 'idle',
      );
      // Needs you and failed tie: the later one first; then working; then the rest.
      expect(tree.map((computer) => computer.machine)).toEqual(['coder', 'windows', 'mac', 'tower']);
      const mac = tree[2]!;
      expect(mac.repos.map((repo) => repo.repo)).toEqual(['widgets', 'lineup']);
      expect(mac.repos[0]!.branches.map((branch) => [branch.branch, branch.status])).toEqual([
        ['feat/a', 'working'],
        ['feat/b', 'done'],
      ]);
    });

    it('gives a branch the most urgent state of its sessions', () => {
      const states: Record<string, WorkStatus> = { a: 'working', b: 'failed', c: 'done' };
      const [computer] = groupByPlace([make('a', {}), make('b', {}), make('c', {})], (session) => states[session.id]!);
      expect(computer!.repos[0]!.branches[0]!.status).toBe('failed');
    });
  });

  describe('sub-agents', () => {
    const agent = (stream: string, over: Partial<SessionAgent> = {}): SessionAgent => ({
      stream,
      type: 'Explore',
      description: stream,
      launched_at_index: 0,
      messages: 1,
      ...over,
    });

    it('reads a state leniently: none from an older hub, idle for stopped or unknown', () => {
      expect(agentWorkStatus('working')).toBe('working');
      expect(agentWorkStatus('done')).toBe('done');
      expect(agentWorkStatus('failed')).toBe('failed');
      expect(agentWorkStatus('stopped')).toBe('idle');
      expect(agentWorkStatus('later_state')).toBe('idle');
      expect(agentWorkStatus(undefined)).toBeNull();
      expect(agentWorkStatus(null)).toBeNull();
      expect(agentWorkStatus(3)).toBeNull();
    });

    it('indents each sub-agent under the one that launched it', () => {
      const rows = agentTree([
        agent('a'),
        agent('b', { parent: 'a' }),
        agent('c', { parent: null }),
        agent('d', { parent: 'b' }),
        agent('e', { parent: 'a' }),
      ]);
      expect(rows.map((row) => [row.agent.stream, row.depth])).toEqual([
        ['a', 0],
        ['b', 1],
        ['d', 2],
        ['e', 1],
        ['c', 0],
      ]);
    });

    it('stays flat without parents, and survives an unknown parent, itself or a loop', () => {
      expect(agentTree([agent('a'), agent('b')]).map((row) => row.depth)).toEqual([0, 0]);
      const odd = agentTree([
        agent('a', { parent: 'gone' }),
        agent('b', { parent: 'b' }),
        agent('c', { parent: 'd' }),
        agent('d', { parent: 'c' }),
        agent('e', { parent: 4 as unknown as string }),
      ]);
      expect(odd.map((row) => row.agent.stream).sort()).toEqual(['a', 'b', 'c', 'd', 'e']);
      expect(odd.find((row) => row.agent.stream === 'a')!.depth).toBe(0);
    });

    it('sums the strip’s line and picks the most active state', () => {
      const summary = agentsSummary([agent('a', { state: 'working' }), agent('b', { state: 'done' }), agent('c', { state: 'done' })]);
      expect(summary).toMatchObject({ total: 3, working: 1, done: 2, failed: 0, lead: 'working' });
      expect(agentsSummaryLine(summary)).toBe('1 en cours · 2 terminés');
      expect(agentsSummary([agent('a', { state: 'failed' }), agent('b', { state: 'done' })]).lead).toBe('failed');
      expect(agentsSummary([agent('a', { state: 'stopped' })]).lead).toBe('idle');
      const older = agentsSummary([agent('a'), agent('b')]);
      expect(older.lead).toBeNull();
      expect(agentsSummaryLine(older)).toBe('2 sous-agents');
    });

    it('writes a row’s sub-agents line, with those working when the hub says so', () => {
      expect(agentsLine({ agents: 3, agents_working: 1 })).toBe('3 sous-agents · 1 en cours');
      expect(agentsLine({ agents: 3 })).toBe('3 sous-agents');
      expect(agentsLine({ agents: 1, agents_working: 0 })).toBe('1 sous-agent');
      expect(agentsLine({ agents: 2, agents_working: 9 })).toBe('2 sous-agents · 2 en cours');
      expect(agentsLine({ agents: 0, agents_working: 0 })).toBeNull();
    });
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
