import { describe, expect, it } from 'vitest';
import type { Issue, PullRequest } from '../../../api/dev';
import { baseInput, findFollowed, fromPullRequest, parseSource, proposeBranch, slug, sourceInput } from './startSource';

const issue = { id: 'i', number: 123, owner: 'acme', repo: 'widgets', url: 'https://github.com/acme/widgets/issues/123', title: 'Export is slow' } as Issue;
const pr = { id: 'p', number: 9, url: 'https://github.com/acme/widgets/pull/9', title: 'Speed up', source: 'fix/speed', host: 'github' } as PullRequest;

describe('parseSource', () => {
  it('reads #123, a bare number and the addresses of both hosts', () => {
    expect(parseSource('#123')).toMatchObject({ number: 123, known: false });
    expect(parseSource(' 45 ')).toMatchObject({ number: 45 });
    expect(parseSource('https://github.com/acme/widgets/issues/7')).toMatchObject({ kind: 'issue', number: 7, host: 'github', slug: 'acme/widgets' });
    expect(parseSource('https://github.com/acme/widgets/pull/8')).toMatchObject({ kind: 'pr', number: 8 });
    expect(parseSource('https://gitlab.com/g/sub/p/-/merge_requests/3')).toMatchObject({ kind: 'pr', number: 3, host: 'gitlab', slug: 'g/sub/p' });
    expect(parseSource('https://gitlab.com/g/p/-/issues/4')).toMatchObject({ kind: 'issue', host: 'gitlab' });
  });
  it('refuses anything else', () => {
    for (const text of ['', 'abc', 'http://github.com/a/b/issues/1', 'https://evil.example/a/b/issues/1', 'https://github.com/a/b/-/issues/1', 'https://gitlab.com/a/b/issues/1']) {
      expect(parseSource(text)).toBeNull();
    }
  });
});

describe('branch proposal', () => {
  it('slugs the title and keeps a conventional type', () => {
    expect(slug('Fix the CSV export!')).toBe('fix-the-csv-export');
    expect(proposeBranch(123, 'Export is slow')).toBe('fix/123-export-is-slow');
    expect(proposeBranch(5, 'feat(export): Add CSV')).toBe('feat/5-add-csv');
    expect(proposeBranch(6, '???')).toBe('fix/6');
    expect(proposeBranch(7, 'a'.repeat(100)).length).toBeLessThanOrEqual(50);
  });

  it('names a tracker issue by its key', () => {
    expect(proposeBranch(12, 'Crash on start', 'ENG-12')).toBe('fix/eng-12-crash-on-start');
    expect(proposeBranch(12, 'feat: Dark mode', 'OPS-12')).toBe('feat/ops-12-dark-mode');
    expect(proposeBranch(12, '???', 'ENG-12')).toBe('fix/eng-12');
  });
});

describe('base and source inputs', () => {
  it('accepts what the runner accepts', () => {
    expect(baseInput('default', '')).toEqual({ kind: 'default' });
    expect(baseInput('branch', 'origin/release/1.2')).toEqual({ kind: 'branch', ref: 'origin/release/1.2' });
    expect(baseInput('branch', '--force')).toBeNull();
    expect(baseInput('branch', 'a..b')).toBeNull();
    expect(baseInput('commit', 'abc1234')).toEqual({ kind: 'commit', ref: 'abc1234' });
    expect(baseInput('commit', 'main')).toBeNull();
  });
  it('names the head of a pull request and nothing is sent for an unknown host', () => {
    expect(fromPullRequest(pr)).toMatchObject({ kind: 'pr', host: 'github', head: 'fix/speed' });
    expect(sourceInput({ kind: 'pr', number: 1, url: 'https://dev.azure.com/x', title: 't', head: 'h' })).toBeNull();
  });
  it('finds a followed item, the issue first for a bare number', () => {
    expect(findFollowed({ kind: 'issue', number: 123 }, [issue], [pr])).toMatchObject({ kind: 'issue', number: 123 });
    expect(findFollowed({ kind: 'issue', number: 9 }, [issue], [pr])).toMatchObject({ kind: 'pr', number: 9 });
    expect(findFollowed({ kind: 'issue', number: 99 }, [issue], [pr])).toBeNull();
  });
});
