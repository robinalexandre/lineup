import { describe, expect, it } from 'vitest';
import { checkRun, fixer, hooked, listOf, nightly, refusedRun } from '../features/automations/testFixtures';
import { readAutomation, readAutomationList, readDetail, readRun, readTarget, readTrigger } from './automations';

describe('reading the automations leniently', () => {
  it('reads a whole list, skipping what it does not know', () => {
    const list = readAutomationList(listOf([nightly, fixer, hooked]));
    expect(list.automations.map((a) => a.id)).toEqual([nightly.id, fixer.id, hooked.id]);
    expect(list.automations[0]).not.toHaveProperty('later_field');
    expect(list.automations[0]!.target).toEqual({ kind: 'session', machine: 'mac', repo: 'widgets', branch: 'chore/deps', mode: 'acceptEdits' });
    expect(list.automations[0]!.trigger).toEqual({ kind: 'schedule', cron: '0 3 * * *', next_at: '2026-11-27T02:00:00Z' });
    expect(list.automations[1]!.last_run?.event).toEqual({
      kind: 'check_failed',
      repo: 'me/widgets',
      number: 12,
      check: 'test',
      label: null,
      branch: 'feat/csv',
    });
    expect(list.automations[2]!.trigger).toEqual({ kind: 'webhook', url: hooked.trigger.url });
    expect(list.triggers).toEqual({ schedule: true, check_failed: true, issue_labeled: false, webhook: true });
    expect(list.timezone).toBe('Europe/Paris');
    expect(list.limits.runs_per_hour).toBe(6);
    // An older server names no default mode for a session target.
    expect(list.default_session_mode).toBeNull();
    const newer = readAutomationList(listOf([], { session_modes: ['default', 'acceptEdits', 'plan', 'auto'], default_session_mode: 'auto' }));
    expect(newer.default_session_mode).toBe('auto');
    expect(newer.session_modes).toContain('auto');
  });

  it('keeps the others when one automation cannot be read', () => {
    const list = readAutomationList(listOf([nightly, { name: 'no id' }, 'junk', null, fixer]));
    expect(list.automations.map((a) => a.id)).toEqual([nightly.id, fixer.id]);
  });

  it('falls back on what a partial or an empty answer leaves out', () => {
    const list = readAutomationList({});
    expect(list.automations).toEqual([]);
    expect(list.targets).toEqual({ session: true, job: true });
    expect(list.triggers.webhook).toBe(true);
    expect(list.session_modes).toEqual(['default', 'acceptEdits', 'plan']);
    expect(list.complexities).toEqual(['simple', 'normal', 'complex']);
    expect(list.limits).toEqual({ automations: 50, name: 80, prompt: 8000, runs_per_hour: 6 });
    expect(list.timezone).toBeNull();
    expect(readAutomationList({ targets: { session: false, job: 'yes' } }).targets).toEqual({ session: false, job: true });
  });

  it('keeps a target or a trigger of a newer hub by its name', () => {
    expect(readTarget({ kind: 'robot', arm: 2 })).toEqual({ kind: 'other', name: 'robot' });
    expect(readTarget(null)).toEqual({ kind: 'other', name: '' });
    expect(readTrigger({ kind: 'moon_phase' })).toEqual({ kind: 'other', name: 'moon_phase' });
    expect(readTrigger({ kind: 'check_failed', repo: 'me/widgets', check: '' })).toEqual({ kind: 'check_failed', repo: 'me/widgets', check: null });
    expect(readAutomation({ ...nightly, enabled: 'yes', last_run: 'junk' })).toMatchObject({ enabled: false, last_run: null });
  });

  it('reads a run with an unknown cause, state or code as it is, and a bad event as none', () => {
    expect(readRun(refusedRun)).toMatchObject({ status: 'refused', code: 'computer_off', result: { state: 'refused', session_id: null } });
    const later = readRun({ ...checkRun, cause: 'satellite', status: 'held', event: ['x'], result: { state: 'sleeping' } });
    expect(later).toMatchObject({ cause: 'satellite', status: 'held', event: null, result: { state: 'sleeping' } });
    expect(readRun({ ...checkRun, event: { kind: 'label', number: '7' } })?.event).toMatchObject({ number: null });
    expect(readRun({ at: 'x' })).toBeNull();
    expect(readRun({ id: 'ar_1' })).toMatchObject({ cause: 'manual', tainted: false, status: 'started', result: { state: 'unknown' } });
  });

  it('reads one automation with its runs, and refuses an answer without one', () => {
    const detail = readDetail({ automation: nightly, runs: [checkRun, 'junk', refusedRun] });
    expect(detail.automation.id).toBe(nightly.id);
    expect(detail.runs.map((run) => run.id)).toEqual([checkRun.id, refusedRun.id]);
    expect(() => readDetail({ runs: [] })).toThrow();
  });
});
