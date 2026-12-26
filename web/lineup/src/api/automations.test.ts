import { describe, expect, it } from 'vitest';
import { checkRun, fixer, hooked, listOf, nightly, refusedRun } from '../features/automations/testFixtures';
import { readAutomation, readAutomationList, readDetail, readRun, readTarget, readTrigger } from './automations';

describe('reading the automations leniently', () => {
  it('reads a whole list, skipping what it does not know', () => {
    const list = readAutomationList(listOf([nightly, fixer, hooked]));
    expect(list.automations.map((a) => a.id)).toEqual([nightly.id, fixer.id, hooked.id]);
    expect(list.automations[0]).not.toHaveProperty('later_field');
    expect(list.automations[0]!.target).toEqual({
      kind: 'session',
      machine: 'mac',
      repo: 'widgets',
      branch: 'chore/deps',
      agent: null,
      mode: 'acceptEdits',
      precheck: null,
      precheck_digest: null,
    });
    expect(list.automations[0]!.trigger).toEqual({ kind: 'schedule', cron: '0 3 * * *', grace_minutes: null, next_at: '2026-11-27T02:00:00Z' });
    expect(list.automations[1]!.last_run?.event).toEqual({
      kind: 'check_failed',
      repo: 'me/widgets',
      number: 12,
      check: 'test',
      label: null,
      branch: 'feat/csv',
      author: null,
      environment: null,
      result: null,
    });
    expect(list.automations[2]!.trigger).toEqual({ kind: 'webhook', url: hooked.trigger.url });
    expect(list.triggers).toMatchObject({ schedule: true, check_failed: true, issue_labeled: false, webhook: true, pr_opened: false });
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
    // An older hub offers nothing of what came later: no continue target, no GitHub event.
    expect(list.targets).toEqual({ session: true, continue: false, job: true });
    expect(list.capabilities).toEqual([]);
    expect(list.templates).toEqual([]);
    expect(list.triggers.webhook).toBe(true);
    expect(list.triggers.pr_merged).toBe(false);
    expect(list.session_modes).toEqual(['default', 'acceptEdits', 'plan']);
    expect(list.complexities).toEqual(['simple', 'normal', 'complex']);
    expect(list.limits).toMatchObject({ automations: 50, name: 80, prompt: 8000, runs_per_hour: 6, default_grace_minutes: 15 });
    expect(list.timezone).toBeNull();
    expect(readAutomationList({ targets: { session: false, job: 'yes' } }).targets).toEqual({ session: false, continue: false, job: true });
  });

  it('reads the GitHub triggers, the continue target, a precheck, a grace, templates and what a run left', () => {
    expect(readTrigger({ kind: 'pr_merged', repo: 'me/w', branch: '', label: 'agent', author_me: true })).toEqual({
      kind: 'pr_merged',
      repo: 'me/w',
      branch: null,
      label: 'agent',
      author_me: true,
    });
    expect(readTrigger({ kind: 'schedule', cron: '0 3 * * *', grace_minutes: 0 })).toMatchObject({ grace_minutes: 0 });
    expect(readTarget({ kind: 'continue', session_id: 'abc-1' })).toEqual({ kind: 'continue', session_id: 'abc-1', mode: 'default' });
    expect(readTarget({ kind: 'session', machine: 'mac', repo: 'w', precheck: 'make check', precheck_digest: '3f9a0c1e5b7d2a44' })).toMatchObject({
      precheck: 'make check',
      precheck_digest: '3f9a0c1e5b7d2a44',
    });
    const list = readAutomationList({
      capabilities: ['triggers', 'precheck'],
      templates: [{ id: 'pr_review', name: 'Daily PR review', prompt: 'Review.', trigger: { kind: 'schedule', cron: '0 9 * * 1-5' } }, { id: 'x' }],
      targets: { continue: true },
      triggers: { pr_opened: true },
    });
    expect(list.templates).toEqual([{ id: 'pr_review', name: 'Daily PR review', prompt: 'Review.', cron: '0 9 * * 1-5' }]);
    expect(list.targets.continue).toBe(true);
    expect(list.triggers.pr_opened).toBe(true);
    const ended = readRun({
      ...checkRun,
      note: 'Update the runner.',
      result: {
        state: 'done',
        usage: { input_tokens: 100, output_tokens: 50, cache_read_tokens: 10, cost_usd: 0.12, estimated: true },
        last_reply: 'All done.',
      },
    });
    expect(ended).toMatchObject({ note: 'Update the runner.', result: { usage: { tokens: 160, cost_usd: 0.12 }, last_reply: 'All done.' } });
    expect(readRun({ ...checkRun, result: { state: 'done', usage: 'junk' } })?.result.usage).toBeNull();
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
