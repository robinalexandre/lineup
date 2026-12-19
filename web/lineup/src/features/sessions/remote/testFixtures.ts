/** What the hub answers on the routes of docs/hub-api.md §8.4, fictional. Tests only. */

import { SESSION_ID } from '../testFixtures';

export const NEW_SESSION_ID = '9b1d2c3e-4f5a-4b6c-8d7e-0f1a2b3c4d5e';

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
      runner_version: '1.0',
      ready: true,
      // A newer hub's field: skipped.
      later_field: { x: 1 },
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

const base = {
  machine: 'mac',
  session_id: SESSION_ID,
  repo: 'widgets',
  branch: null,
  permission_mode: 'default',
  held: null,
  stop_requested: false,
  created_at: '2026-11-26T14:30:00Z',
  expires_at: '2026-11-28T14:30:00Z',
  started_at: null,
  finished_at: null,
  detail: null,
  prompt: null,
};

export const commands = [
  { ...base, id: 'rc_0000000000000001', kind: 'send', text: 'Run the tests again', state: 'queued', held: 'open_in_terminal' },
  { ...base, id: 'rc_0000000000000002', kind: 'send', text: 'Fix the lint', state: 'running', started_at: '2026-11-26T14:31:00Z' },
  { ...base, id: 'rc_0000000000000003', kind: 'send', text: null, state: 'done', finished_at: '2026-11-26T14:20:00Z' },
  { ...base, id: 'rc_0000000000000004', kind: 'send', text: null, state: 'expired', finished_at: '2026-11-25T14:20:00Z' },
];

export const permissionPrompt = {
  id: 'rp_0000000000000001',
  command_id: 'rc_0000000000000002',
  session_id: SESSION_ID,
  machine: 'mac',
  kind: 'permission',
  tool: 'Bash',
  summary: 'Run the test suite',
  detail: 'npm test',
  questions: null,
  state: 'pending',
  decision: null,
  message: null,
  answers: null,
  created_at: '2026-11-26T14:32:00Z',
  expires_at: '2026-11-26T15:02:00Z',
  answered_at: null,
  // What a later hub adds (#406): read past, never needed.
  risk: 'low',
};

export const questionPrompt = {
  ...permissionPrompt,
  id: 'rp_0000000000000002',
  kind: 'question',
  tool: 'AskUserQuestion',
  summary: null,
  detail: null,
  questions: [
    {
      question: 'Which format?',
      header: 'Format',
      multi_select: false,
      options: [
        { label: 'CSV', description: 'Plain text' },
        { label: 'JSON', description: null },
      ],
    },
    {
      question: 'Which columns?',
      header: null,
      multi_select: true,
      options: [
        { label: 'Date', description: null },
        { label: 'Amount', description: null },
        { label: 'Payee', description: null },
      ],
    },
  ],
};

/** A prompt of a hub with #406: risky, with what "always for this session" would allow. */
export const riskyPrompt = {
  ...permissionPrompt,
  id: 'rp_0000000000000003',
  summary: 'Push the branch',
  detail: 'git push --force origin feat/export',
  risk: { level: 'high', reasons: ['force push'] },
  default_decision: 'deny',
  session_rules: ['Bash(git push:*)'],
  session_digest: 'a'.repeat(64),
  scope: null,
  pushed: true,
};

/** A runner of #418 and later: it takes images and "send now". */
export const newerStatus = {
  ...remoteStatus,
  machines: [{ ...remoteStatus.machines[0], runner_version: '1.1' }, remoteStatus.machines[1]],
};

/** A runner of #421 and later with shell commands turned on, on a hub with `sessions_shell`. */
export const shellStatus = {
  ...remoteStatus,
  machines: [{ ...remoteStatus.machines[0], runner_version: '1.3', shell: 'on' }, remoteStatus.machines[1]],
};

/** What `GET /sessions/remote/quick-commands` answers: one repo with two commands, another with one. */
export const quickCommands = {
  repos: [
    {
      repo: 'widgets',
      commands: [
        { id: 'qc_1a2b3c4d', label: 'Tests', command: 'npm test' },
        { id: 'qc_5e6f7a8b', label: null, command: 'npm run lint -- --fix\nnpm run format' },
      ],
    },
    { repo: 'gadgets', commands: [{ id: 'qc_9c0d1e2f', label: 'Build', command: 'make build' }] },
  ],
  limits: { per_repo: 3, repos: 100, command: 200, label: 10 },
};

export const shellCommands = [
  { ...base, id: 'rc_0000000000000011', kind: 'shell', text: 'npm test\nnpm run lint', state: 'queued', timeout_seconds: 60, permission_mode: 'default' },
  {
    ...base,
    id: 'rc_0000000000000012',
    kind: 'shell',
    text: null,
    state: 'done',
    timeout_seconds: 120,
    detail: 'exit 0 in 2 s',
    started_at: '2026-11-26T14:20:00Z',
    finished_at: '2026-11-26T14:20:02Z',
  },
  { ...base, id: 'rc_0000000000000013', kind: 'shell', text: null, state: 'failed', timeout_seconds: 60, detail: 'stopped after 60 s', finished_at: '2026-11-26T14:10:00Z' },
];

/** The second confirmation of a `!` command that changes shared node_modules. */
export const shellPrompt = {
  ...permissionPrompt,
  id: 'rp_0000000000000011',
  command_id: 'rc_0000000000000011',
  tool: 'Shell',
  summary: null,
  detail: 'npm install left-pad',
  risk: { level: 'high', reasons: ['changes node_modules/.venv shared with your main checkout'] },
  default_decision: 'deny',
  session_rules: [],
  session_digest: null,
  scope: null,
  pushed: false,
};

const message = { ts: '2026-11-26T14:20:00Z', origin: 'human', images: 0, tools: null, agent: null, duration_ms: null, ok: null };
const LONG_OUTPUT = Array.from({ length: 30 }, (_, i) => `line ${i + 1}`).join('\n');

/** A transcript with two `!` commands and their outputs, and a kind a later hub adds. */
export const shellMessages = {
  messages: [
    { ...message, index: 0, role: 'user', kind: 'prompt', text: 'Fix the importer' },
    { ...message, index: 1, role: 'user', kind: 'shell', text: 'npm test' },
    { ...message, index: 2, role: 'user', kind: 'shell_output', text: 'FAIL src/importer.test.ts\n  expected 2 to be 3', ok: false },
    { ...message, index: 3, role: 'user', kind: 'shell', text: 'ls -1' },
    { ...message, index: 4, role: 'user', kind: 'shell_output', text: LONG_OUTPUT, ok: true },
    { ...message, index: 5, role: 'user', kind: 'hologram', text: null },
    { ...message, index: 6, role: 'assistant', kind: 'text', origin: null, text: 'The test still fails on the date.' },
  ],
  first_index: 0,
  last_index: 6,
  total: 7,
};

export const activityPage = {
  items: [
    { seq: 1, command_id: 'rc_0000000000000002', kind: 'tool', tool: 'Bash', key: null, text: 'Running Bash: npm test', at: '2026-11-26T14:32:00Z' },
    { seq: 2, command_id: 'rc_0000000000000002', kind: 'text', tool: null, key: 'msg_01:0', text: 'All green', at: '2026-11-26T14:33:00Z' },
    { seq: 3, command_id: 'rc_0000000000000002', kind: 'text', tool: null, key: 'msg_01:0', text: 'All green so far', at: '2026-11-26T14:34:00Z' },
    // A kind a later hub adds: skipped.
    { seq: 4, command_id: 'rc_0000000000000002', kind: 'thinking', text: 'x', at: '2026-11-26T14:34:00Z' },
  ],
  last: 4,
  active: true,
};

export const rights = {
  session_id: SESSION_ID,
  machine: 'mac',
  command_id: 'rc_0000000000000002',
  reported_at: '2026-11-26T14:31:00Z',
  rights: {
    permission_mode: 'default',
    default_mode: { value: 'acceptEdits', source: 'project' },
    permissions: [
      { kind: 'allow', rule: 'Bash(npm test:*)', source: 'project' },
      { kind: 'ask', rule: 'Bash(git push:*)', source: 'local' },
      { kind: 'deny', rule: 'Read(./.env)', source: 'project' },
    ],
    hooks: [
      { event: 'PostToolUse', matcher: 'Edit', type: 'command', command: 'npx prettier --write', source: 'project' },
      { event: 'PermissionRequest', matcher: null, type: 'command', command: 'python3 -I session_remote.py hook', source: 'runner' },
    ],
    files: [
      { source: 'project', path: '.claude/settings.json', found: true },
      { source: 'local', path: '.claude/settings.local.json', found: false },
      { source: 'runner', path: 'this run’s settings', found: true },
    ],
    truncated: true,
  },
};

/** The rights of a hub with `sessions_shell`: how `!` commands run on the session's computer. */
export const shellRights = {
  ...rights,
  shell: { computer: 'off', timeout_seconds: { default: 60, max: 600 }, output_chars: 30000, shared_confirm: true },
};

const worktree = { repo: 'widgets', branch: 'feat/a', remove: false, kept: null, archive: null, sessions: [], prs: [] };

/** A runner's clean-up report: two worktrees to remove (one after an archive script), four kept. */
export const cleanupReport = {
  removal: 'on',
  reported_at: '2026-11-26T14:30:00Z',
  worktrees: [
    { ...worktree, id: 'w1', branch: 'feat/merged', remove: true },
    { ...worktree, id: 'w2', branch: 'feat/archived', remove: true, archive: 'pending' },
    { ...worktree, id: 'w3', repo: 'gadgets', branch: 'feat/dirty', kept: 'uncommitted' },
    { ...worktree, id: 'w4', repo: 'gadgets', branch: 'feat/open', kept: 'pr_open' },
    { ...worktree, id: 'w5', branch: 'feat/archive-broken', kept: 'archive_failed', archive: 'timeout' },
    { ...worktree, id: 'w6', branch: 'feat/later', kept: 'something_new' },
  ],
};

export const cleanupStatus = (cleanup: unknown) => ({
  ...remoteStatus,
  machines: [{ ...remoteStatus.machines[0], cleanup }, remoteStatus.machines[1]],
});

/** A runner of 1.22 with terminals turned on, on a hub with `sessions_terminal` (§8.22). */
export const terminalStatus = {
  ...remoteStatus,
  machines: [{ ...remoteStatus.machines[0], runner_version: '1.22', terminal: 'on' }, remoteStatus.machines[1]],
};

/** A runner of 1.23 whose Claude Code can continue from an earlier message and fork (§8.25). */
export const rewindStatus = {
  ...remoteStatus,
  machines: [
    {
      ...remoteStatus.machines[0],
      runner_version: '1.23',
      agents: [{ id: 'claude', supports: { prompts: true, questions: true, session_rules: true, images: true, send_now: true, shell: true, rewind: true } }],
    },
    remoteStatus.machines[1],
  ],
};

/** The rights of a hub with `sessions_terminal`: what a terminal from the app may do there. */
export const terminalRights = {
  ...rights,
  terminal: { computer: 'on', idle_seconds: { app: 300, input: 1800 }, output_chars: 200000, kept_after_close: false },
};

export const OPENED_TERMINAL = {
  id: 'tm_0123456789abcdef',
  machine: 'mac',
  session_id: 'a',
  state: 'open',
  cols: 80,
  rows: 24,
  exit_code: null,
  detail: null,
};
