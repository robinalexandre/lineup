import { afterEach, describe, expect, it, vi } from 'vitest';
import { HubClient } from './client';
import { getSessionChanges, readSessionChanges } from './sessionChanges';

describe('readSessionChanges', () => {
  it('reads the answer, skipping unknown fields and odd values one by one', () => {
    const read = readSessionChanges({
      changes: {
        id: 'c1',
        base: 'b'.repeat(40),
        base_ref: 'start',
        head: 'a'.repeat(40),
        branch: 'feat/x',
        reported_at: '2026-12-12T10:00:00Z',
        extra: { anything: true },
        committed: { additions: 'many', deletions: 2, changed_files: 1, truncated: 'yes', files: [{ path: 'a.py', hunks: 'no' }, { nope: 1 }] },
        uncommitted: {
          additions: 0,
          deletions: 0,
          changed_files: 1,
          truncated: true,
          files: [
            { path: 'logo.png', status: 'modified', no_patch: true, image: { type: 'image/png', before: 'AAA', after: null } },
            { path: 'bad.png', image: { type: 'text/html', before: 'x', after: 'y' } },
          ],
        },
      },
      request: { id: 'ch_1', state: 'mystery', detail: 7 },
      runner: 'sleeping',
      notes: [{ id: 'n1', path: 'a.py', start_line: 3, end_line: 1, list: 'committed', resolved: false }, { id: 2 }],
    });
    expect(read.runner).toBe('none');
    expect(read.request).toEqual({ id: 'ch_1', state: 'queued', detail: null, created_at: null });
    const changes = read.changes!;
    expect(changes.base_ref).toBe('start');
    expect(changes.committed).toMatchObject({ additions: 0, deletions: 2, changed_files: 1, truncated: false });
    expect(changes.committed.files.map((f) => f.path)).toEqual(['a.py']);
    expect(changes.committed.files[0]!.hunks).toEqual([]);
    expect(changes.uncommitted.truncated).toBe(true);
    expect(changes.uncommitted.files[0]!.image).toEqual({ type: 'image/png', before: 'AAA', after: null });
    expect(changes.uncommitted.files[1]!.image).toBeNull();
    expect(read.notes).toHaveLength(1);
    expect(read.notes[0]).toMatchObject({ id: 'n1', list: 'committed', start_line: 3, end_line: 3 });
    expect(read.unresolved).toBe(1);
  });

  it('keeps the runner and notes when no changes came yet', () => {
    const read = readSessionChanges({ changes: null, request: null, runner: 'needs_update', notes: [] });
    expect(read).toEqual({ changes: null, request: null, runner: 'needs_update', notes: [], unresolved: 0 });
    expect(readSessionChanges('nonsense')).toMatchObject({ changes: null, runner: 'none', notes: [] });
  });
});

describe('getSessionChanges', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('reads a 404 as a server without the routes', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => new Response(JSON.stringify({ detail: 'Not found.', code: 'not_found' }), { status: 404 })),
    );
    await expect(getSessionChanges(new HubClient({ getToken: () => 'token' }), 's1')).resolves.toBeNull();
  });
});
