/** A computer's worktrees in Settings › Sessions (docs/hub-api.md §8.13): list, Remove now, kept branches. */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readWorktrees } from '../../../../api/sessionsWorktrees';
import { forgetStepUp } from '../../../../auth/passkey';
import { inEnglish } from '../../../../test/english';
import { fixtures } from '../../../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../../../test/renderApp';
import { sessionFixtures } from '../../testFixtures';
import { remoteStatus } from '../testFixtures';
import { bytesText } from './Worktrees';

const NOW = new Date('2026-11-26T14:35:00Z');
const WT = 'wt_0123456789abcdef';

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

const worktree = (extra: object = {}) => ({
  id: WT,
  repo: 'widgets',
  branch: 'feat/export',
  name: 'lineup-feat-export',
  sessions: ['3f2a9c1e-0000-4000-8000-000000000001'],
  size_bytes: 1_250_000_000,
  size_complete: true,
  last_activity: '2026-11-26T14:00:00Z',
  local: 'clean',
  uncommitted: 0,
  unpushed: 0,
  ignored_files: 0,
  prs: [],
  ...extra,
});

const view = (extra: object = {}) => ({
  machine: 'mac',
  runner: 'ready',
  runner_version: '1.14',
  manage: 'on',
  reported_at: '2026-11-26T14:30:00Z',
  worktrees: [worktree()],
  branches: [{ id: 'br_0123456789abcdef', repo: 'widgets', branch: 'feat/old', commits: 2 }],
  requests: [],
  ...extra,
});

const started = { request: { id: 'wm_1', kind: 'remove', target: WT, state: 'queued' } };

async function open(body: unknown, extra: Record<string, unknown> = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/remote': { body: remoteStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    'GET /hub/v1/sessions/computers/mac/worktrees': { body },
    ...extra,
  });
  renderApp('/settings/sessions');
  const section = await screen.findByRole('region', { name: 'Pilot sessions from Lineup' });
  const user = userEvent.setup({ advanceTimers: () => undefined });
  await user.click(await within(section).findByRole('button', { name: 'Manage worktrees' }));
  await within(section).findByRole('group', { name: 'Worktrees on this computer' });
  return { section, calls, user };
}

describe('the worktrees of a computer', () => {
  it('lists each one with its size, sessions, activity and git state, and the kept branches', async () => {
    const { section } = await open(view({ worktrees: [worktree(), worktree({ id: 'wt_1111111111111111', branch: 'feat/dirty', local: 'uncommitted', uncommitted: 2 })] }));
    const group = within(section).getByRole('group', { name: 'Worktrees on this computer' });
    expect(group).toHaveTextContent('widgets · feat/export');
    expect(group).toHaveTextContent('1.3 GB on disk');
    expect(group).toHaveTextContent('1 session');
    expect(group).toHaveTextContent('Last activity 35 min ago');
    expect(group).toHaveTextContent('Nothing to lose');
    expect(group).toHaveTextContent('Has uncommitted changes');
    expect(group).toHaveTextContent('List read 5 min ago');
    const kept = within(group).getByRole('list', { name: 'Kept branches' });
    expect(kept).toHaveTextContent('widgets · feat/old');
    expect(kept).toHaveTextContent('2 commits not pushed yet');
  });

  it('removes a clean worktree after one confirmation, without force', async () => {
    const { section, calls, user } = await open(view(), {
      'POST /hub/v1/sessions/computers/mac/worktrees/wt_0123456789abcdef/remove': { status: 202, body: started },
    });
    await user.click(within(section).getAllByRole('button', { name: 'Remove now' })[0]!);
    expect(within(section).getByText(/Removing this worktree frees 1\.3 GB/)).toBeInTheDocument();
    await user.click(within(section).getAllByRole('button', { name: 'Remove now' }).at(-1)!);
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    const post = calls.find((call) => call.method === 'POST')!;
    expect(post.path).toBe(`/hub/v1/sessions/computers/mac/worktrees/${WT}/remove`);
    expect(post.body).toEqual({ confirmed: true });
  });

  it('asks again with what would be lost, then removes with force', async () => {
    const { section, calls, user } = await open(view({ worktrees: [worktree({ local: 'unpushed', unpushed: 3, uncommitted: 1 })] }), {
      'POST /hub/v1/sessions/computers/mac/worktrees/wt_0123456789abcdef/remove': { status: 202, body: started },
    });
    await user.click(within(section).getAllByRole('button', { name: 'Remove now' })[0]!);
    const confirm = within(section).getByRole('group', { name: 'Remove now' });
    expect(confirm).toHaveTextContent('Removing it now would lose work');
    expect(confirm).toHaveTextContent('1 changed or new file');
    expect(confirm).toHaveTextContent('3 commits not pushed yet');
    await user.click(within(confirm).getByRole('button', { name: 'Remove anyway' }));
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    expect(calls.find((call) => call.method === 'POST')!.body).toEqual({ confirmed: true, force: true });
  });

  it('shows the disk space freed and the runner’s reason when it refuses', async () => {
    const requests = [
      { id: 'wm_9', kind: 'remove', target: 'wt_9999999999999999', state: 'done', freed_bytes: 2_000_000_000, created_at: '2026-11-26T14:34:00Z' },
      { id: 'wm_8', kind: 'remove', target: WT, state: 'refused', code: 'archive_failed', created_at: '2026-11-26T14:34:30Z' },
    ];
    const { section } = await open(view({ requests }));
    const group = within(section).getByRole('group', { name: 'Worktrees on this computer' });
    expect(group).toHaveTextContent('2 GB freed in this session');
    expect(group).toHaveTextContent('The archive script failed: the worktree stays.');
  });

  it('deletes a kept branch after a confirmation', async () => {
    const { section, calls, user } = await open(view(), {
      'POST /hub/v1/sessions/computers/mac/branches/br_0123456789abcdef/delete': { status: 202, body: { request: { id: 'wm_2', kind: 'delete_branch', state: 'queued' } } },
    });
    await user.click(within(section).getByRole('button', { name: 'Delete branch' }));
    expect(within(section).getByText('Deleting feat/old loses its commits for good.')).toBeInTheDocument();
    await user.click(within(section).getAllByRole('button', { name: 'Delete branch' }).at(-1)!);
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    expect(calls.find((call) => call.method === 'POST')!.body).toEqual({ confirmed: true });
  });

  it('says what is wrong instead of offering a removal: old runner, off switch, busy worktree', async () => {
    const { section } = await open(view({ runner: 'needs_update', manage: 'off', worktrees: [worktree({ local: 'open_session' })] }));
    const group = within(section).getByRole('group', { name: 'Worktrees on this computer' });
    expect(group).toHaveTextContent('too old to manage worktrees');
    expect(group).toHaveTextContent('session_remote.py manage on');
    expect(within(group).getAllByRole('button', { name: 'Remove now' })[0]).toBeDisabled();
    expect(within(group).getByRole('button', { name: 'Refresh' })).toBeDisabled();
  });
});

describe('reading and sizes', () => {
  it('reads leniently', () => {
    const read = readWorktrees({ runner: 'later', worktrees: [{ id: 'wt_1', local: 'brand-new', size_bytes: -1 }, { nope: 1 }], branches: [7], requests: [{ id: 'wm_1', state: 'odd' }] });
    expect(read.runner).toBe('none');
    expect(read.worktrees).toMatchObject([{ id: 'wt_1', local: 'unknown', size_bytes: null }]);
    expect(read.branches).toEqual([]);
    expect(read.requests[0]?.state).toBe('failed');
  });

  it('writes sizes in decimal units', () => {
    expect(bytesText(0)).toBe('0 B');
    expect(bytesText(1_250_000)).toBe('1.3 MB');
    expect(bytesText(250_000_000)).toBe('250 MB');
  });
});
