import { afterEach, describe, expect, it } from 'vitest';
import { readRun } from '../../api/automations';
import { HubError } from '../../api/errors';
import { PasskeyCancelled } from '../../auth/passkey';
import { languageChoice } from '../../shared/i18n';
import { inEnglish } from '../../test/english';
import {
  automationErrorText,
  changedParts,
  cronLooksRight,
  cronOf,
  eventFacts,
  fieldOf,
  firedByEvent,
  graceSummary,
  runStateText,
  runWorkStatus,
  scheduleFormOf,
  scheduleShape,
  scheduleSummary,
  targetSummary,
  triggerSummary,
  trustRefusal,
  usageText,
} from './model';
import { checkRun, nightlyRun, refusedRun } from './testFixtures';

afterEach(() => {
  languageChoice.set(null);
});

const run = (raw: unknown) => readRun(raw)!;

describe('a schedule in words', () => {
  it('reads the common shapes of a cron line', () => {
    expect(scheduleShape('0 3 * * *')).toEqual({ kind: 'daily', hour: 3, minute: 0 });
    expect(scheduleShape('30 7 * * 1-5')).toEqual({ kind: 'weekdays', hour: 7, minute: 30 });
    expect(scheduleShape('30 7 * * MON-FRI')).toEqual({ kind: 'weekdays', hour: 7, minute: 30 });
    expect(scheduleShape('0 9 * * mon')).toEqual({ kind: 'weekly', day: 1, hour: 9, minute: 0 });
    expect(scheduleShape('0 9 * * 7')).toEqual({ kind: 'weekly', day: 0, hour: 9, minute: 0 });
    expect(scheduleShape('15 6 1 * *')).toEqual({ kind: 'monthly', date: 1, hour: 6, minute: 15 });
    expect(scheduleShape('*/15 * * * *')).toEqual({ kind: 'everyMinutes', n: 15 });
    expect(scheduleShape('5 * * * *')).toEqual({ kind: 'hourly', minute: 5 });
    expect(scheduleShape('@daily')).toEqual({ kind: 'daily', hour: 0, minute: 0 });
    expect(scheduleShape('@weekly')).toEqual({ kind: 'weekly', day: 0, hour: 0, minute: 0 });
    expect(scheduleShape('0 3 * 1 *')).toBeNull();
    expect(scheduleShape('0 3,15 * * *')).toBeNull();
    expect(scheduleShape('0 3 * * 1,3')).toBeNull();
    expect(scheduleShape('61 3 * * *')).toBeNull();
    expect(scheduleShape('@yearly')).toBeNull();
    expect(scheduleShape('nonsense')).toBeNull();
  });

  it('says it in English', () => {
    inEnglish();
    expect(scheduleSummary('0 3 * * *')).toMatch(/^Every day at 0?3:00/);
    expect(scheduleSummary('30 7 * * 1-5')).toMatch(/^Weekdays at 0?7:30/);
    expect(scheduleSummary('0 9 * * mon')).toMatch(/^Every Monday at 0?9:00/);
    expect(scheduleSummary('*/15 * * * *')).toBe('Every 15 minutes');
    expect(scheduleSummary('@hourly')).toBe('Every hour');
    expect(scheduleSummary('0 3,15 * * *')).toBe('Cron 0 3,15 * * *');
  });

  it('says it in French, with French hours', () => {
    languageChoice.set('fr');
    // The hours keep their no-break spaces ("3 h 00").
    expect(scheduleSummary('0 3 * * *')).toMatch(/^Chaque jour à 3\sh\s00$/);
    expect(scheduleSummary('30 7 * * 1-5')).toMatch(/^En semaine à 7\sh\s30$/);
    expect(scheduleSummary('0 9 * * 1')).toMatch(/^Chaque lundi à 9\sh\s00$/);
  });

  it('turns the form into a cron line and back', () => {
    expect(cronOf({ preset: 'daily', time: '03:00', day: 1, cron: '' })).toBe('0 3 * * *');
    expect(cronOf({ preset: 'weekdays', time: '07:30', day: 1, cron: '' })).toBe('30 7 * * 1-5');
    expect(cronOf({ preset: 'weekly', time: '09:05', day: 0, cron: '' })).toBe('5 9 * * 0');
    expect(cronOf({ preset: 'custom', time: '', day: 1, cron: ' 0  3 * * * ' })).toBe('0 3 * * *');
    expect(cronOf({ preset: 'custom', time: '', day: 1, cron: '0 3 *' })).toBeNull();
    expect(cronOf({ preset: 'daily', time: '25:00', day: 1, cron: '' })).toBeNull();

    expect(scheduleFormOf('30 7 * * 1-5')).toMatchObject({ preset: 'weekdays', time: '07:30' });
    expect(scheduleFormOf('0 9 * * 5')).toMatchObject({ preset: 'weekly', time: '09:00', day: 5 });
    expect(scheduleFormOf('*/10 * * * *')).toMatchObject({ preset: 'custom', cron: '*/10 * * * *' });
    expect(scheduleFormOf(null)).toMatchObject({ preset: 'daily', time: '03:00' });
    expect(cronLooksRight('@monthly')).toBe(true);
    expect(cronLooksRight('0 3 * * * *')).toBe(false);
  });
});

describe('targets, triggers and runs in words', () => {
  it('sums a target and a trigger up in one line', () => {
    inEnglish();
    const session = { kind: 'session' as const, machine: 'mac', repo: 'widgets', mode: 'default', precheck: null, precheck_digest: null };
    expect(targetSummary({ ...session, branch: 'chore/deps' })).toBe('mac · widgets · chore/deps');
    expect(targetSummary({ ...session, branch: null })).toBe('mac · widgets');
    expect(targetSummary({ kind: 'continue', session_id: 'abc-1', mode: 'default' })).toContain('abc-1');
    expect(targetSummary({ kind: 'job', repo: 'me/widgets', complexity: 'normal' })).toBe('Job · me/widgets');
    expect(triggerSummary({ kind: 'check_failed', repo: 'me/widgets', check: null })).toBe('When a check fails on me/widgets');
    expect(triggerSummary({ kind: 'check_failed', repo: 'me/widgets', check: 'test' })).toBe('When the check “test” fails on me/widgets');
    expect(triggerSummary({ kind: 'issue_labeled', repo: 'me/widgets', label: 'agent' })).toBe(
      'When an issue gets the label “agent” on me/widgets',
    );
    expect(triggerSummary({ kind: 'webhook', url: null })).toBe('When its webhook is called');
    expect(triggerSummary({ kind: 'other', name: 'moon' })).toContain('moon');
  });

  it('says a GitHub event with its filters, a precheck stop and a run’s cost', () => {
    inEnglish();
    expect(triggerSummary({ kind: 'pr_opened', repo: null, branch: null, label: null, author_me: false })).toBe('A pull request is opened');
    expect(triggerSummary({ kind: 'review_requested', repo: 'me/widgets', branch: 'main', label: 'agent', author_me: true })).toBe(
      'A review is requested of you · repository me/widgets · main · label “agent” · mine',
    );
    expect(firedByEvent('pr_merged')).toBe(true);
    expect(firedByEvent('schedule')).toBe(false);
    expect(graceSummary({ kind: 'schedule', cron: '0 3 * * *', grace_minutes: 0, next_at: null })).toBe('A missed time is not caught up');
    expect(graceSummary({ kind: 'schedule', cron: '0 3 * * *', grace_minutes: null, next_at: null })).toBeNull();
    expect(runStateText(run({ id: 'x', result: { state: 'skipped_precheck' } }))).toBe('Skipped by its precheck');
    expect(runStateText(run({ id: 'x', result: { state: 'precheck_not_accepted' } }))).toBe('Precheck not accepted on the computer yet');
    expect(usageText({ tokens: 12345, cost_usd: 0.12 })).toBe('12,345 tokens, about $0.12 at the API’s prices');
    expect(usageText({ tokens: 5, cost_usd: null })).toBe('5 tokens');
  });

  it('maps a run to the shared states, with its words', () => {
    inEnglish();
    expect(runWorkStatus(run(nightlyRun))).toBe('done');
    expect(runWorkStatus(run(checkRun))).toBe('working');
    expect(runWorkStatus(run(refusedRun))).toBe('failed');
    expect(runWorkStatus(run({ id: 'x', status: 'skipped', code: 'rate_limited', result: { state: 'skipped' } }))).toBe('idle');
    expect(runWorkStatus(run({ id: 'x', status: 'started', result: { state: 'queued' } }))).toBe('idle');
    expect(runStateText(run(refusedRun))).toBe('Refused · the computer turned it off on its side');
    expect(runStateText(run({ id: 'x', status: 'skipped', code: 'still_running' }))).toBe('Skipped · the previous run wasn’t over');
    expect(runStateText(run({ id: 'x', status: 'refused', code: 'acts_unasked' }))).toMatch(/^Refused · an event never starts an agent/);
    expect(runStateText(run({ id: 'x', status: 'refused', code: 'no_plan_mode' }))).toMatch(/no plan mode from Lineup/);
    expect(runStateText(run({ id: 'x', status: 'refused', code: 'from_the_future', detail: 'Later reason.' }))).toBe('Refused · Later reason.');
    expect(runStateText(run({ id: 'x', result: { state: 'queued', held: 'open_in_terminal' } }))).not.toBe('Waiting for the computer');
    expect(runStateText(run({ id: 'x', result: { state: 'sleeping' } }))).toBe('Unknown state');
    expect(eventFacts(run(checkRun).event)).toEqual(['me/widgets', '#12', 'check “test”', 'branch feat/csv']);
  });
});

describe('the form and the errors', () => {
  it('names the field a 422 points at', () => {
    expect(fieldOf('target.repo', 'session')).toBe('folder');
    expect(fieldOf('target.repo', 'job')).toBe('repo');
    expect(fieldOf('trigger.cron', 'session')).toBe('cron');
    expect(fieldOf('trigger.repo', 'job')).toBe('triggerRepo');
    expect(fieldOf('name', 'job')).toBe('name');
    expect(fieldOf('Idempotency-Key', 'job')).toBeNull();
    expect(fieldOf(undefined, 'job')).toBeNull();
  });

  it('sends only what changed', () => {
    const before = { name: 'A', prompt: 'P', target: { kind: 'job' as const, repo: 'me/w', complexity: 'normal' }, trigger: { kind: 'webhook' as const } };
    expect(changedParts(before, { ...before })).toEqual({});
    expect(changedParts(before, { ...before, name: 'B', trigger: { kind: 'schedule', cron: '0 3 * * *' } })).toEqual({
      name: 'B',
      trigger: { kind: 'schedule', cron: '0 3 * * *' },
    });
  });

  it('says each refusal in words', () => {
    inEnglish();
    const refusal = (code: string, status = 403) => new HubError({ code: 'forbidden', status, detail: 'x', body: { code } });
    expect(automationErrorText(refusal('untrusted_pairing'))).toMatch(/^This device was paired with a browser code/);
    expect(automationErrorText(refusal('no_passkey'))).toMatch(/^This browser has no passkey/);
    expect(automationErrorText(refusal('too_many', 409), 50)).toBe('You already have 50 automations, the most there can be. Delete one first.');
    expect(automationErrorText(new HubError({ code: 'not_found', status: 404, detail: 'x' }))).toBe('This automation no longer exists.');
    expect(automationErrorText(new PasskeyCancelled())).toBe('Passkey check cancelled.');
    expect(trustRefusal(refusal('no_passkey'))).toBe(true);
    expect(trustRefusal(refusal('passkey_required'))).toBe(false);
  });
});
