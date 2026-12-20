import { describe, expect, it } from 'vitest';
import type { SavedPrompts, SlashItem } from '../../../api/sessionAids';
import {
  filterSlash,
  foldersIn,
  mentionInsert,
  mentionToken,
  promptProblem,
  promptsFor,
  replaceTrigger,
  searchPaths,
  slashInsert,
  triggerAt,
  withPrompt,
} from './model';

type Options = { files: boolean; command: '/' | '$' | null };
const both: Options = { files: true, command: '/' };
const at = (text: string, options: Options = both) => triggerAt(text, text.length, options);

describe('when a menu opens', () => {
  it('opens the files menu on a word that starts with @', () => {
    expect(at('look at @src/ap')).toEqual({ kind: 'file', start: 8, end: 15, query: 'src/ap' });
    expect(at('@')).toEqual({ kind: 'file', start: 0, end: 1, query: '' });
    expect(at('see\n@README')).toMatchObject({ kind: 'file', query: 'README' });
    expect(at('a @"my')).toMatchObject({ kind: 'file', query: 'my' });
    // A space ends the word: the menu closes.
    expect(at('a @my fi')).toBeNull();
  });

  it('never opens on an email address, a handle inside a word, or a quoted at sign', () => {
    expect(at('write to me@example.com')).toBeNull();
    expect(at('user@')).toBeNull();
    expect(at('see (@src')).toBeNull();
  });

  it('opens the commands menu only at the start of the message, while a name could follow', () => {
    expect(at('/co')).toEqual({ kind: 'command', start: 0, end: 3, query: 'co' });
    expect(at('  /fix-issue')).toMatchObject({ kind: 'command', query: 'fix-issue' });
    expect(at('/plugin:lint')).toMatchObject({ kind: 'command', query: 'plugin:lint' });
    expect(at('then /compact')).toBeNull();
    expect(at('/usr/bin/env')).toBeNull();
    expect(at('/etc/hosts')).toBeNull();
    expect(at('/')).toMatchObject({ kind: 'command', query: '' });
  });

  it('uses $ for Codex and ignores / there', () => {
    const codex = { files: true, command: '$' as const };
    expect(at('$sh', codex)).toMatchObject({ kind: 'command', query: 'sh' });
    expect(at('/sh', codex)).toBeNull();
    expect(at('$5 for lunch', codex)).toBeNull();
    expect(at('$HOME/bin', codex)).toBeNull();
  });

  it('opens nothing for an agent without commands, or with the files menu off', () => {
    expect(at('/co', { files: true, command: null })).toBeNull();
    expect(at('@src', { files: false, command: '/' })).toBeNull();
  });

  it('opens nothing when the caret is in the middle of a word or the box is empty', () => {
    expect(triggerAt('@src/app', 3, both)).toBeNull();
    expect(triggerAt('@src app', 4, both)).toMatchObject({ kind: 'file', query: 'src' });
    expect(triggerAt('', 0, both)).toBeNull();
    expect(triggerAt('@a', 0, both)).toBeNull();
  });

  it('replaces only the word that opened it', () => {
    const trigger = at('fix @src/ap now'.slice(0, 11))!;
    expect(replaceTrigger('fix @src/ap now', trigger, '@src/app.py ')).toEqual({
      text: 'fix @src/app.py  now',
      caret: 'fix @src/app.py '.length,
    });
  });
});

describe('searching paths', () => {
  const files = ['README.md', 'src/app.py', 'src/lib/util.py', 'src/lib/app_test.py', 'docs/guide.md', 'my notes/todo.txt', 'Makefile'];
  const folders = foldersIn(files.map((path) => ({ path, size: 1 })));

  it('lists the top of the folder when nothing is typed, folders first', () => {
    expect(searchPaths(files, folders, '').map((hit) => hit.path)).toEqual(['docs', 'my notes', 'src', 'Makefile', 'README.md']);
  });

  it('ranks a name that starts with the text, then one that holds it, then a path that holds it', () => {
    const found = searchPaths(files, folders, 'app').map((hit) => hit.path);
    expect(found.slice(0, 2)).toEqual(['src/app.py', 'src/lib/app_test.py']);
    expect(searchPaths(files, folders, 'lib/ut').map((hit) => hit.path)).toContain('src/lib/util.py');
    expect(searchPaths(files, folders, 'sbu').map((hit) => hit.path)).toEqual(['src/lib/util.py']);
    expect(searchPaths(files, folders, 'ReadMe').map((hit) => hit.path)).toEqual(['README.md']);
  });

  it('finds folders too, and nothing for a stranger', () => {
    expect(searchPaths(files, folders, 'src/lib/').map((hit) => hit.path)).toContain('src/lib');
    expect(searchPaths(files, folders, 'zzz')).toEqual([]);
  });

  it('stays quick on a large repository', () => {
    const big = Array.from({ length: 20_000 }, (_, i) => `packages/p${i % 200}/src/module${i}/index.ts`);
    const bigFolders = foldersIn(big.map((path) => ({ path, size: 1 })));
    const started = performance.now();
    const found = searchPaths(big, bigFolders, 'mod12345', 40);
    expect(performance.now() - started).toBeLessThan(1500);
    expect(found.length).toBeLessThanOrEqual(40);
  });
});

describe('writing a mention the way each agent expects', () => {
  it('writes @path for the agents that take it and the bare path for Codex', () => {
    expect(mentionToken('claude', 'src/app.py', false)).toBe('@src/app.py');
    expect(mentionToken('gemini', 'src/app.py', false)).toBe('@src/app.py');
    expect(mentionToken('codex', 'src/app.py', false)).toBe('src/app.py');
  });

  it('quotes a path with a space or an odd character', () => {
    expect(mentionToken('claude', 'my notes/todo (1).txt', false)).toBe('@"my notes/todo (1).txt"');
    expect(mentionToken('codex', 'my notes/todo.txt', false)).toBe('"my notes/todo.txt"');
    expect(mentionToken('claude', 'a&b/c$d.txt', false)).toBe('@"a&b/c$d.txt"');
    expect(mentionToken('claude', 'dossier/été.md', false)).toBe('@"dossier/été.md"');
  });

  it('never offers a path that cannot be quoted', () => {
    expect(mentionToken('claude', 'say "hi".txt', false)).toBeNull();
    expect(mentionToken('claude', 'back\\slash', false)).toBeNull();
    expect(mentionToken('claude', 'line\nbreak', false)).toBeNull();
  });

  it('ends a file with a space and leaves a plain folder open for the next letters', () => {
    expect(mentionInsert('claude', { path: 'src/app.py', folder: false })).toBe('@src/app.py ');
    expect(mentionInsert('claude', { path: 'src', folder: true })).toBe('@src/');
    expect(mentionInsert('claude', { path: 'my dir', folder: true })).toBe('@"my dir/" ');
    expect(mentionInsert('claude', { path: 'q"x', folder: true })).toBeNull();
  });
});

describe('commands and skills', () => {
  const items: SlashItem[] = [
    { name: 'compact', kind: 'command', scope: 'builtin', description: null },
    { name: 'ship', kind: 'skill', scope: 'project', description: 'Open the pull request' },
    { name: 'fix-issue', kind: 'command', scope: 'user', description: 'Fix a GitHub issue' },
    { name: 'tools:lint', kind: 'skill', scope: 'plugin', description: 'Lint everything' },
  ];

  it('keeps names first, then descriptions, and everything for an empty query', () => {
    expect(filterSlash(items, '')).toHaveLength(4);
    expect(filterSlash(items, 'sh').map((i) => i.name)).toEqual(['ship']);
    expect(filterSlash(items, 'lint').map((i) => i.name)).toEqual(['tools:lint']);
    expect(filterSlash(items, 'issue').map((i) => i.name)).toEqual(['fix-issue']);
    expect(filterSlash(items, 'pull').map((i) => i.name)).toEqual(['ship']);
    expect(filterSlash(items, 'nothing')).toEqual([]);
  });

  it('writes the sign of the agent before the name, with a space after', () => {
    expect(slashInsert('/', items[1]!)).toBe('/ship ');
    expect(slashInsert('$', items[3]!)).toBe('$tools:lint ');
  });
});

describe('saved prompts', () => {
  const one = (id: string, label = '', text = id) => ({ id, label, text, space: 'perso' as const });
  const saved: SavedPrompts = {
    all: [one('a1', 'Answer in French')],
    repos: [{ repo: 'widgets', prompts: [one('r1', '', 'Review the diff\nand list risks')] }],
    limits: { per_scope: 30, repos: 100, text: 4000, label: 40 },
  };

  it('offers the repository first and the ones for all after', () => {
    expect(promptsFor(saved, 'widgets').map((row) => [row.scope, row.prompt.id])).toEqual([
      ['repo', 'r1'],
      ['all', 'a1'],
    ]);
    expect(promptsFor(saved, 'other').map((row) => row.scope)).toEqual(['all']);
    expect(promptsFor(saved, null).map((row) => row.scope)).toEqual(['all']);
    expect(promptsFor(null, 'widgets')).toEqual([]);
  });

  it('puts a prompt at the caret on a line of its own', () => {
    expect(withPrompt('', 0, 'Do it')).toEqual({ text: 'Do it', caret: 5 });
    expect(withPrompt('Context here', 12, 'Do it')).toEqual({ text: 'Context here\n\nDo it', caret: 19 });
    expect(withPrompt('Before After', 6, 'Do it').text).toBe('Before\n\nDo it\n\nAfter');
  });

  it('names the first row that breaks a limit', () => {
    const limits = { text: 10, label: 5 };
    const row = (label: string, text: string) => ({ key: label + text, label, text });
    expect(promptProblem([row('ok', 'fine')], limits)).toBeNull();
    expect(promptProblem([row('ok', 'fine'), row('', '  ')], limits)).toEqual({ index: 1, field: 'text', code: 'textEmpty' });
    expect(promptProblem([row('toolong', 'x')], limits)).toEqual({ index: 0, field: 'label', code: 'labelLong' });
    expect(promptProblem([row('a', 'x'.repeat(11))], limits)).toEqual({ index: 0, field: 'text', code: 'textLong' });
  });
});
