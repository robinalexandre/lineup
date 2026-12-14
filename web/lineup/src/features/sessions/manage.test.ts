import { describe, expect, it } from 'vitest';
import type { SessionSummary } from '../../api/overview';
import { changed } from './manage';
import { DEFAULT_FILTER, filterFromParams, filterParams, isDefaultFilter, listEndpointFilter } from './model';

const session = { id: 's1', title: 'Fix the importer', pinned: false, archived: false, done_means: null, has_note: false } as SessionSummary;

describe('changed', () => {
  it('shows a rename, a pin, an archive, a note and a done-means line at once', () => {
    const next = changed(session, { title: 'Importer rewrite', pinned: true, archived: true, note: '## Plan', done_means: 'CI is green' });
    expect(next).toMatchObject({ title: 'Importer rewrite', pinned: true, archived: true, done_means: 'CI is green', has_note: true });
  });

  it('keeps what a change leaves out and clears a note given as null', () => {
    const noted = { ...session, has_note: true, done_means: 'Merged' };
    expect(changed(noted, { pinned: true })).toMatchObject({ title: 'Fix the importer', has_note: true, done_means: 'Merged' });
    expect(changed(noted, { note: null, done_means: null })).toMatchObject({ has_note: false, done_means: null });
  });
});

describe('the archived filter', () => {
  it('rides the URL and asks the hub for the archived sessions only', () => {
    const filter = { ...DEFAULT_FILTER, archived: true };
    expect(isDefaultFilter(filter)).toBe(false);
    expect(filterParams(filter)).toEqual({ archived: '1' });
    expect(filterFromParams(new URLSearchParams('archived=1')).archived).toBe(true);
    expect(listEndpointFilter(filter, new Date('2026-12-14T10:00:00Z')).archived).toBe('only');
    expect(listEndpointFilter(DEFAULT_FILTER, new Date()).archived).toBeUndefined();
  });
});
