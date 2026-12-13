/** The worktree clean-up preview in Settings › Sessions (docs/hub-api.md §8.4, "Worktrees"): read-only. */

import { screen, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readStatus } from '../../../api/sessionsRemote';
import { forgetStepUp } from '../../../auth/passkey';
import { frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../../test/renderApp';
import { sessionFixtures } from '../testFixtures';
import { cleanupReport, cleanupStatus, remoteStatus } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  forgetStepUp();
});

async function openWith(body: unknown) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/remote': { body },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
  });
  renderApp('/settings/sessions');
  const section = await screen.findByRole('region', { name: 'Pilot sessions from Lineup' });
  return { section, calls, cleanup: section.querySelector<HTMLElement>('.remote-cleanup') };
}

describe('the worktree clean-up preview', () => {
  it('lists what the next pass removes and what stays, with the reasons in words', async () => {
    const { section, cleanup } = await openWith(cleanupStatus(cleanupReport));
    const group = within(cleanup!);
    expect(group.getByText('Worktree clean-up')).toBeInTheDocument();
    expect(cleanup).toHaveTextContent('Clean-up is on: the next pass removes the worktrees listed under “Will be removed”.');
    expect(cleanup).toHaveTextContent('Last report 5 min ago');

    const removed = within(group.getByRole('list', { name: 'Will be removed' }));
    expect(removed.getAllByRole('listitem')).toHaveLength(2);
    expect(removed.getByText('widgets · feat/merged')).toBeInTheDocument();
    expect(removed.getAllByText('An archive script runs first')).toHaveLength(1);

    const kept = within(group.getByRole('list', { name: 'Kept' }));
    expect(kept.getAllByRole('listitem')).toHaveLength(4);
    expect(kept.getByText('Has uncommitted changes')).toBeInTheDocument();
    expect(kept.getByText('Its pull request is still open')).toBeInTheDocument();
    expect(kept.getByText('The archive script failed or timed out: it will be tried again later')).toBeInTheDocument();
    expect(kept.getByText('widgets · feat/later').closest('li')).toHaveTextContent(/Kept$/);

    expect(within(section).queryByRole('button', { name: /clean|archive|remove/i })).toBeNull();
    expect(frenchLeft(section, [])).toEqual([]);
  });

  it('says it is only a preview when the computer’s own switch is off, and how to turn it on', async () => {
    const { cleanup } = await openWith(cleanupStatus({ ...cleanupReport, removal: 'off' }));
    expect(cleanup).toHaveTextContent(
      'Clean-up is off on this computer: this is a preview, nothing is removed. Turn it on there with session_remote.py cleanup on.',
    );
    expect(cleanup).toHaveTextContent('session_remote.py setup NAME --archive-script CMD');
  });

  it('shows a neutral line when the computer has not said its switch', async () => {
    const { cleanup } = await openWith(cleanupStatus({ ...cleanupReport, removal: null }));
    expect(cleanup).toHaveTextContent('Preview from the last report');
  });

  it('says a failed or timed out archive on a worktree that is still listed to be removed', async () => {
    const { cleanup } = await openWith(
      cleanupStatus({
        removal: 'on',
        reported_at: null,
        worktrees: [{ id: 'w1', repo: 'widgets', branch: 'feat/x', remove: true, kept: null, archive: 'failed' }],
      }),
    );
    expect(cleanup).toHaveTextContent('The archive script failed or timed out: it will be tried again later');
    expect(cleanup).not.toHaveTextContent('Last report');
  });

  it('has an empty state when nothing is waiting', async () => {
    const { cleanup } = await openWith(cleanupStatus({ removal: 'on', reported_at: '2026-11-26T14:34:00Z', worktrees: [] }));
    expect(cleanup).toHaveTextContent('No worktree made by this runner is waiting.');
    expect(within(cleanup!).queryByRole('list')).toBeNull();
  });

  it('shows nothing on a hub or a runner without clean-up', async () => {
    const { section, cleanup } = await openWith(remoteStatus);
    expect(cleanup).toBeNull();
    expect(section).not.toHaveTextContent('Worktree clean-up');
  });

  it('shows nothing for a computer without a runner', async () => {
    const status = cleanupStatus(cleanupReport);
    const { cleanup } = await openWith({ ...status, machines: [{ ...status.machines[0], runner: false }, status.machines[1]] });
    expect(cleanup).toBeNull();
  });
});

describe('reading the clean-up report', () => {
  const read = (cleanup: unknown) => readStatus(cleanupStatus(cleanup)).machines[0]!.cleanup;

  it('is null when absent or not an object, so nothing shows', () => {
    expect(readStatus(remoteStatus).machines[0]!.cleanup).toBeNull();
    expect(read('later')).toBeNull();
    expect(read([])).toBeNull();
  });

  it('skips bad worktrees and unknown fields without failing the answer', () => {
    const cleanup = read({
      removal: 'sometimes',
      reported_at: 12,
      later: true,
      worktrees: [
        null,
        'x',
        { repo: 'no id' },
        { id: 'a', repo: 'widgets', branch: 7, remove: true, archive: 'bogus', extra: 1 },
        { id: 'b', repo: 'widgets', branch: 'b', remove: false, kept: 'locked', archive: 'failed' },
        { id: 'c', remove: 'yes' },
      ],
    });
    expect(cleanup).toEqual({
      removal: null,
      reported_at: null,
      worktrees: [
        { id: 'a', repo: 'widgets', branch: null, remove: true, kept: null, archive: null },
        { id: 'b', repo: 'widgets', branch: 'b', remove: false, kept: 'locked', archive: 'failed' },
        { id: 'c', repo: '', branch: null, remove: false, kept: '', archive: null },
      ],
    });
  });

  it('keeps an empty list when worktrees is missing', () => {
    expect(read({ removal: 'on' })?.worktrees).toEqual([]);
  });
});
