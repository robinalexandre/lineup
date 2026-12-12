/** What the hub answers on the routes of docs/hub-api.md §34, fictional. Tests only. */

export const SESSION_RUN_ID = '9b1d2c3e-4f5a-4b6c-8d7e-0f1a2b3c4d5e';

export const nightlyRun = {
  id: 'ar_000000000001',
  at: '2026-11-26T02:00:00Z',
  cause: 'schedule',
  tainted: false,
  event: null,
  status: 'started',
  result: { state: 'done', session_id: SESSION_RUN_ID, held: null },
};

export const checkRun = {
  id: 'ar_000000000002',
  at: '2026-11-26T13:00:00Z',
  cause: 'event',
  tainted: true,
  event: { kind: 'check_failed', repo: 'me/widgets', number: 12, check: 'test', branch: 'feat/csv' },
  status: 'started',
  mode: 'default',
  result: { state: 'running', job: 'a3f1', pull_request: 'https://github.com/me/widgets/pull/13' },
};

export const refusedRun = {
  id: 'ar_000000000003',
  at: '2026-11-25T02:00:00Z',
  cause: 'schedule',
  tainted: false,
  event: null,
  status: 'refused',
  code: 'computer_off',
  detail: 'The computer turned it off.',
  result: { state: 'refused' },
};

export const nightly = {
  id: 'au_0123456789ab',
  name: 'Nightly dependency bump',
  prompt: 'Bump the dependencies and open a PR.',
  enabled: true,
  target: { kind: 'session', machine: 'mac', repo: 'widgets', branch: 'chore/deps', mode: 'acceptEdits' },
  trigger: { kind: 'schedule', cron: '0 3 * * *', next_at: '2026-11-27T02:00:00Z' },
  created_at: '2026-11-20T10:00:00Z',
  updated_at: '2026-11-20T10:00:00Z',
  enabled_at: '2026-11-20T10:00:00Z',
  last_run: nightlyRun,
  // A newer hub's field: skipped.
  later_field: { x: 1 },
};

export const fixer = {
  id: 'au_0123456789ac',
  name: 'Fix the red CI',
  prompt: 'Look at the failing check and fix it.',
  enabled: false,
  target: { kind: 'job', repo: 'me/widgets', complexity: 'normal' },
  trigger: { kind: 'check_failed', repo: 'me/widgets', check: 'test' },
  created_at: '2026-11-21T10:00:00Z',
  updated_at: '2026-11-21T10:00:00Z',
  enabled_at: null,
  last_run: checkRun,
};

export const hooked = {
  id: 'au_0123456789ad',
  name: 'Deploy notes',
  prompt: 'Write the release notes.',
  enabled: false,
  target: { kind: 'session', machine: 'mac', repo: 'gadgets', branch: null, mode: 'plan' },
  trigger: { kind: 'webhook', url: 'https://agent.example.com/hub/v1/automations/au_0123456789ad/webhook' },
  created_at: '2026-11-22T10:00:00Z',
  updated_at: '2026-11-22T10:00:00Z',
  enabled_at: null,
  last_run: null,
};

export function listOf(automations: unknown[], extra: Record<string, unknown> = {}) {
  return {
    automations,
    targets: { session: true, job: true },
    triggers: { schedule: true, check_failed: true, issue_labeled: false, webhook: true },
    timezone: 'Europe/Paris',
    session_modes: ['default', 'acceptEdits', 'plan'],
    complexities: ['simple', 'normal', 'complex'],
    causes: ['schedule', 'event', 'webhook', 'manual'],
    limits: { automations: 50, name: 80, prompt: 8000, runs_per_hour: 6 },
    ...extra,
  };
}

export const remoteStatus = {
  machines: [
    {
      machine: 'mac',
      enabled: true,
      computer: 'on',
      runner: true,
      online: true,
      last_poll_at: '2026-11-26T14:34:00Z',
      repos: [
        { id: 'widgets', default: true },
        { id: 'gadgets', default: false },
      ],
      coder: false,
      runner_version: '1.1',
      ready: true,
    },
    {
      machine: 'windows',
      enabled: false,
      computer: null,
      runner: false,
      online: false,
      last_poll_at: null,
      repos: [],
      coder: false,
      runner_version: null,
      ready: false,
    },
  ],
  queue_hours: { default: 48, max: 168 },
  prompt_minutes: 30,
  permission_modes: ['default', 'acceptEdits', 'plan'],
};
