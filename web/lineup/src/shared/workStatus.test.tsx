import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import type { AttentionItem } from '../api/overview';
import { StatusGlyph, statusTone, statusWord, workStatusOf } from '../design/components';
import {
  commandWorkStatus,
  groupByStatus,
  handoffRunWorkStatus,
  itemWorkStatus,
  prWorkStatus,
  runWorkStatus,
  sessionWorkStatus,
  type WorkStatus,
} from './workStatus';

const item = (tone: AttentionItem['tone'], reason: AttentionItem['reason'], kind: AttentionItem['kind'] = 'pr') => ({
  tone,
  reason,
  kind,
});

describe('the status vocabulary', () => {
  it('maps a session’s reported state, then what the app knows of driving it', () => {
    expect(sessionWorkStatus({ state: 'running' })).toBe('working');
    expect(sessionWorkStatus({ state: 'silent' })).toBe('working');
    expect(sessionWorkStatus({ state: 'waiting' })).toBe('needsYou');
    expect(sessionWorkStatus({ state: 'cut' })).toBe('failed');
    expect(sessionWorkStatus({ state: null })).toBe('idle');
    expect(sessionWorkStatus({ state: null, pr_state: 'done' })).toBe('done');
    expect(sessionWorkStatus({ state: 'running' }, { waitingPrompts: 1 })).toBe('needsYou');
    expect(sessionWorkStatus({ state: null }, { commandRunning: true })).toBe('working');
    expect(sessionWorkStatus({ state: 'waiting' }, { commandRunning: true })).toBe('needsYou');
    // A terminal session's live state (`sessions_live_state`) wins over the older report.
    expect(sessionWorkStatus({ state: null, live: { state: 'working' } })).toBe('working');
    expect(sessionWorkStatus({ state: 'running', live: { state: 'needs_you' } })).toBe('needsYou');
    expect(sessionWorkStatus({ state: null, live: { state: 'done' } })).toBe('done');
    expect(sessionWorkStatus({ state: null, live: { state: 'failed' } })).toBe('failed');
    // An unknown live state, or none, leaves the computer's report as it was.
    expect(sessionWorkStatus({ state: 'cut', live: { state: 'paused' } })).toBe('failed');
    expect(sessionWorkStatus({ state: null, pr_state: 'done', live: null })).toBe('done');
    expect(sessionWorkStatus({ state: null, live: { state: 'done' } }, { waitingPrompts: 1 })).toBe('needsYou');
  });

  it('maps commands, runs, checks and handoffs', () => {
    expect(['queued', 'running', 'done', 'failed', 'canceled', 'expired'].map(commandWorkStatus)).toEqual([
      'idle',
      'working',
      'done',
      'failed',
      'idle',
      'idle',
    ]);
    expect(['passed', 'succeeded', 'issues', 'failed', 'broken', 'expired', 'running', 'queued', 'skipped'].map(runWorkStatus)).toEqual([
      'done',
      'done',
      'done',
      'failed',
      'failed',
      'failed',
      'working',
      'idle',
      'idle',
    ]);
    expect(['running', 'needs-you', 'failed', 'done', 'queued', null].map(handoffRunWorkStatus)).toEqual([
      'working',
      'needsYou',
      'failed',
      'done',
      'idle',
      'idle',
    ]);
  });

  it('reads a red CI as a failure, whatever else the PR waits for', () => {
    expect(prWorkStatus('ci_fix')).toBe('failed');
    expect(prWorkStatus('conflict_fix')).toBe('needsYou');
    expect(prWorkStatus('ci_requeue')).toBe('failed');
    expect(prWorkStatus('ci')).toBe('working');
    expect(prWorkStatus('merge')).toBe('done');
    expect(prWorkStatus('review')).toBe('idle');
  });

  it('sharpens Today’s tone with the reason', () => {
    expect(itemWorkStatus(item('attention', 'run_failed', 'build'))).toBe('failed');
    expect(itemWorkStatus(item('attention', 'ci_fix'))).toBe('failed');
    expect(itemWorkStatus(item('attention', 'ci_requeue'))).toBe('failed');
    expect(itemWorkStatus(item('attention', 'conflict_fix'))).toBe('needsYou');
    expect(itemWorkStatus(item('pending', 'review_requested', 'review'))).toBe('needsYou');
    expect(itemWorkStatus(item('pending', 'running', 'handoff'))).toBe('working');
    expect(itemWorkStatus(item('pending', 'updated', 'issue'))).toBe('idle');
    expect(itemWorkStatus(item('ok', 'ci_green'))).toBe('done');
  });

  it('groups Needs you, Working, Idle, keeping the order inside each', () => {
    const states: [string, WorkStatus][] = [
      ['a', 'idle'],
      ['b', 'working'],
      ['c', 'failed'],
      ['d', 'needsYou'],
      ['e', 'done'],
    ];
    const groups = groupByStatus(states, ([, status]) => status);
    expect(groups.map((group) => [group.group, group.items.map(([id]) => id)])).toEqual([
      ['needsYou', ['c', 'd']],
      ['working', ['b']],
      ['idle', ['a', 'e']],
    ]);
  });

  it('colours the words of a state as its glyph', () => {
    expect(statusTone('attention')).toBe('pending');
    expect(statusTone('failed')).toBe('attention');
    expect(statusTone('ready')).toBe('ok');
    expect(statusTone('running')).toBe('quiet');
    expect(workStatusOf('acknowledged')).toBe('idle');
    expect(statusWord('parked')).toBe('De côté');
  });

  it('labels each glyph with the shared words', () => {
    render(
      <>
        <StatusGlyph work="working" />
        <StatusGlyph work="needsYou" />
        <StatusGlyph work="done" />
        <StatusGlyph work="failed" />
        <StatusGlyph work="idle" />
        <StatusGlyph work="failed" decorative />
      </>,
    );
    for (const name of ['En cours', 'À toi', 'Terminé', 'Échec', 'Au repos']) {
      expect(screen.getByRole('img', { name })).toBeInTheDocument();
    }
    expect(screen.getAllByRole('img')).toHaveLength(5);
  });
});
