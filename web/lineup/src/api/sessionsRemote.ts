/**
 * Talking to a session from the app (docs/hub-api.md §8.4): each computer's switch, the
 * messages sent and the sessions started (commands), the permission prompts and questions
 * a run asks, and the rights a run reported. Every answer is read leniently: an unknown
 * field is skipped, an unknown value falls back, so a newer hub never breaks the screen.
 */

import type { OutboxRequest } from '../shared/outbox';
import { readRightsMcp, type RightsMcp } from './agentMcp';
import type { HubClient } from './client';
import type { ChangedFile, DiffHunk } from './dev';
import type { SessionSummary } from './overview';
import type { Instant } from './types';

export type PermissionMode = 'default' | 'acceptEdits' | 'plan' | 'auto' | (string & {});
export type ComputerSwitch = 'on' | 'off' | null;
/** A coding agent (feature `sessions_agents`): Claude Code unless the hub names another. */
export type CodingAgent = 'claude' | 'codex' | (string & {});

/** What an agent can do from the app on one computer, as its runner reports it. */
export interface AgentSupports {
  prompts: boolean;
  questions: boolean;
  session_rules: boolean;
  images: boolean;
  send_now: boolean;
  shell: boolean;
  /** A new branch from a chosen base, or a pull request's head (runner 1.12); absent before. */
  start_source?: boolean;
  /** The agent takes `/compact` (runner 1.14); absent before. */
  compact?: boolean;
  /** A repository's setup file, sparse presets and per-folder variables (runner 1.16); absent before. */
  repo_setup?: boolean;
  /** One sub-agent or task of a running session can be stopped on its own (runner 1.19); absent before. */
  stop_task?: boolean;
  /** A session open in a terminal can be closed there and continued from here (runner 1.20); absent before. */
  take_over?: boolean;
  /** The conversation can continue from before one of its messages, and fork (runner 1.23); absent before. */
  rewind?: boolean;
  /** The runner reads the commands and skills of a session's folder for the `/` menu (runner 1.23); absent before. */
  slash?: boolean;
}

export interface MachineAgent {
  id: CodingAgent;
  supports: AgentSupports;
  /** The models its runner offers (feature `sessions_race`, runner 1.6); [] = the agent's default only. */
  models?: string[];
  /** The reasoning efforts its runner says it takes (runner 1.14); absent or [] = none offered. */
  efforts?: string[];
  /** The modes an agent reached through ACP offers and Lineup knows the meaning of (runner 1.23); absent or [] = none. */
  modes?: AgentMode[];
}

/**
 * `ask`: it asks before it acts; `plan`: read only; `edits`: it edits unasked (goes with accept edits);
 * `skip`: it approves everything by itself and nothing reviews it: never what auto means, only an explicit
 * choice, confirmed for that one message, on a computer that allowed it (`allowed`).
 */
export type AgentModeKind = 'ask' | 'plan' | 'edits' | 'skip';

export interface AgentMode {
  id: string;
  name: string;
  kind: AgentModeKind;
  /** Always true for a mode that asks; a `skip` one only while the computer's own switch allows it. */
  allowed: boolean;
}

const AGENT_MODE_KINDS: readonly string[] = ['ask', 'plan', 'edits', 'skip'];

function agentModes(value: unknown): AgentMode[] | undefined {
  if (!Array.isArray(value)) return undefined;
  const found: AgentMode[] = [];
  for (const item of value as unknown[]) {
    if (typeof item !== 'object' || item === null) continue;
    const mode = item as Record<string, unknown>;
    if (typeof mode.id !== 'string' || typeof mode.kind !== 'string' || !AGENT_MODE_KINDS.includes(mode.kind)) continue;
    found.push({
      id: mode.id,
      name: typeof mode.name === 'string' && mode.name ? mode.name : mode.id,
      kind: mode.kind as AgentModeKind,
      // A runner that does not say allows no mode that asks nothing.
      allowed: mode.kind !== 'skip' || mode.allowed === true,
    });
  }
  return found;
}

const EVERYTHING: AgentSupports = {
  prompts: true,
  questions: true,
  session_rules: true,
  images: true,
  send_now: true,
  shell: true,
};

/** Claude Code alone, with everything: what a hub or a runner without agents means. */
export const CLAUDE_ONLY: MachineAgent[] = [{ id: 'claude', supports: EVERYTHING }];

export interface RemoteRepo {
  id: string;
  default: boolean;
  /** The sparse presets of the repository's approved setup file (runner 1.16); [] without any. */
  sparse: string[];
}

export interface RemoteMachine {
  machine: string;
  enabled: boolean;
  computer: ComputerSwitch;
  runner: boolean;
  online: boolean;
  last_poll_at: Instant | null;
  repos: RemoteRepo[];
  coder: boolean;
  runner_version: string | null;
  ready: boolean;
  /** Shell commands from the app, the computer's own switch; null from a runner older than 1.3. */
  shell: ComputerSwitch;
  /** Terminals from the app, the computer's own switch (runner 1.22); null before it says. */
  terminal: ComputerSwitch;
  /** The hub expects a newer runner than this computer's; false on an older hub. */
  runner_needs_update: boolean;
  /** The worktree clean-up preview; null from a hub or a runner without it. */
  cleanup: MachineCleanup | null;
  /** The coding agents its runner found; Claude Code alone on an older hub or runner. */
  agents: MachineAgent[];
}

export type CleanupArchive = 'pending' | 'failed' | 'timeout' | null;

export interface CleanupWorktree {
  id: string;
  repo: string;
  branch: string | null;
  /** The next clean-up pass removes it. */
  remove: boolean;
  /** Why it stays when it is not removed; any string a newer hub sends. */
  kept: string | null;
  archive: CleanupArchive;
}

export interface MachineCleanup {
  /** The computer's own switch; off means the list is only a preview. */
  removal: ComputerSwitch;
  reported_at: Instant | null;
  worktrees: CleanupWorktree[];
}

export interface QuickCommand {
  id: string;
  label: string | null;
  command: string;
}

export interface QuickCommandRepo {
  repo: string;
  commands: QuickCommand[];
}

export interface QuickCommandLimits {
  per_repo: number;
  repos: number;
  command: number;
  label: number;
}

export interface QuickCommands {
  repos: QuickCommandRepo[];
  limits: QuickCommandLimits;
}

export interface QuickCommandInput {
  id?: string;
  label?: string;
  command: string;
}

export interface RemoteStatus {
  machines: RemoteMachine[];
  queue_hours: { default: number; max: number };
  prompt_minutes: number;
  permission_modes: PermissionMode[];
  /** The mode new sessions and messages start in; null from a server that names none. */
  default_permission_mode: PermissionMode | null;
}

export type CommandState = 'queued' | 'running' | 'done' | 'failed' | 'canceled' | 'expired' | 'unknown';
export type CommandHeld = 'open_in_terminal' | 'busy' | (string & {}) | null;

export interface PromptOption {
  label: string;
  description: string | null;
}

export interface PromptQuestion {
  question: string;
  header: string | null;
  multi_select: boolean;
  options: PromptOption[];
}

export type PromptKind = 'permission' | 'question' | 'plan' | (string & {});
export type PromptState = 'pending' | 'answered' | 'expired' | 'canceled' | 'unknown';

/** The runner's judgment of a prompt; `normal` when the hub sent none (an older hub). */
export interface PromptRisk {
  level: 'normal' | 'high';
  reasons: string[];
}

export interface RemotePrompt {
  id: string;
  command_id: string | null;
  session_id: string | null;
  machine: string | null;
  kind: PromptKind;
  tool: string | null;
  summary: string | null;
  detail: string | null;
  questions: PromptQuestion[] | null;
  state: PromptState;
  decision: string | null;
  message: string | null;
  answers: Record<string, unknown> | null;
  risk: PromptRisk;
  /** What the app preselects; null when the hub did not say (an older hub). */
  default_decision: 'allow' | 'deny' | null;
  /** What "always for this session" allows; [] when not offered. */
  session_rules: string[];
  session_digest: string | null;
  scope: string | null;
  pushed: boolean;
  created_at: Instant | null;
  expires_at: Instant | null;
  answered_at: Instant | null;
}

export interface CommandAttachment {
  type: string;
  media_type: string | null;
  bytes: number | null;
}

/** An image sent with a message (§8.4): its bytes in base64. */
export interface ImageUpload {
  type: 'image';
  media_type: string;
  data: string;
}

export type ActivityKind = 'tool' | 'text' | 'turn_end';

export interface ActivityItem {
  seq: number;
  command_id: string;
  kind: ActivityKind;
  tool: string | null;
  key: string | null;
  text: string | null;
  at: Instant | null;
}

export interface ActivityPage {
  items: ActivityItem[];
  last: number;
  active: boolean;
}

export interface RemoteCommand {
  id: string;
  machine: string;
  kind: 'send' | 'start' | 'shell' | (string & {});
  session_id: string;
  repo: string | null;
  branch: string | null;
  permission_mode: PermissionMode;
  text: string | null;
  state: CommandState;
  held: CommandHeld;
  stop_requested: boolean;
  created_at: Instant | null;
  expires_at: Instant | null;
  started_at: Instant | null;
  finished_at: Instant | null;
  detail: string | null;
  prompt: RemotePrompt | null;
  /** Sent with "send now". */
  now: boolean;
  /** The images sent with it, listed without their data; [] on an older hub. */
  attachments: CommandAttachment[];
  attempts: number;
  /** A shell command's time limit; null for the others and on an older hub. */
  timeout_seconds: number | null;
  /** The model asked for (feature `sessions_race`); null for the agent's default and on an older hub. */
  model?: string | null;
  /** The effort asked for (runner 1.14); null for the agent's default and on an older hub. */
  effort?: string | null;
  /** The mode an ACP agent was asked to work in (runner 1.23); null for the agent's own and on an older hub. */
  agent_mode?: string | null;
  /** Feature `sessions_queue` (§8.17): still waiting and not taken, so it can be edited, moved and merged. */
  editable?: boolean;
  /** Its place among the session's waiting messages (1 is taken first). */
  position?: number | null;
  /** A failed message that holds back the ones behind it until Retry or Discard. */
  paused?: boolean;
  retryable?: boolean;
  /** How the reply was cut short: `max_tokens`, `max_turns` or `interrupted`. */
  cut_off?: string | null;
}

/** A race's run diff (§8.10): the files in the shape of a PR's (§7.1). */
export interface RaceDiff {
  base: string | null;
  reported_at: Instant | null;
  additions: number;
  deletions: number;
  changed_files: number;
  truncated: boolean;
  /** Null in the list of races: only one race read whole carries the lines. */
  files: ChangedFile[] | null;
}

export interface RaceTests {
  label: string;
  ok: boolean | null;
  at: Instant | null;
}

export interface RaceRun {
  index: number;
  agent: CodingAgent;
  model: string | null;
  branch: string | null;
  session_id: string;
  session: SessionSummary | null;
  command: RemoteCommand | null;
  state: CommandState | null;
  outcome: 'kept' | 'discarded' | null;
  diff: RaceDiff | null;
  tests: RaceTests | null;
}

/** One prompt raced by several runs on one computer (feature `sessions_race`, §8.10). */
export interface Race {
  id: string;
  machine: string;
  repo: string | null;
  title: string | null;
  permission_mode: PermissionMode;
  created_at: Instant | null;
  kept: string | null;
  kept_at: Instant | null;
  runs: RaceRun[];
}

export interface RaceRunInput {
  /** Claude Code when absent. */
  agent?: CodingAgent;
  /** One of the computer's `models` for that agent; absent for the agent's default. */
  model?: string;
}

export type RuleKind = 'allow' | 'ask' | 'deny';

export interface RightsRule {
  kind: RuleKind;
  rule: string;
  source: string;
}

export interface RightsHook {
  event: string;
  matcher: string | null;
  type: string | null;
  command: string;
  source: string;
}

export interface RightsFile {
  source: string;
  path: string;
  found: boolean;
}

export interface Rights {
  permission_mode: PermissionMode | null;
  default_mode: { value: string; source: string } | null;
  permissions: RightsRule[];
  hooks: RightsHook[];
  files: RightsFile[];
  truncated: boolean;
  /** Runner 1.16: the repository's setup file and the variables' names; null from an older runner. */
  setup: RightsSetup | null;
  /** Runner 1.22: the MCP servers and skills the run loaded (names, never a command); null from an older runner. */
  mcp: RightsMcp | null;
}

export type SetupFileStatus = 'none' | 'approved' | 'not_approved' | 'changed' | 'invalid';

export interface RightsSetup {
  file: { status: SetupFileStatus; sha256: string | null; preset: string | null };
  /** Names only: a value never leaves the computer. */
  env: string[];
  untrusted: boolean;
}

export interface SessionRights {
  session_id: string;
  machine: string | null;
  command_id: string | null;
  reported_at: Instant | null;
  rights: Rights | null;
  /** How shell commands from the app run on the session's computer; null on a hub without them. */
  shell: ShellRights | null;
  /** What a terminal from the app may do there; null on a hub without terminals. */
  terminal: TerminalRights | null;
}

export interface TerminalRights {
  computer: ComputerSwitch;
  idle_seconds: { app: number; input: number };
  output_chars: number;
  /** Always false: nothing a terminal showed or took is kept once it closes. */
  kept_after_close: boolean;
}

export interface ShellRights {
  computer: ComputerSwitch;
  timeout_seconds: { default: number; max: number };
  output_chars: number;
  shared_confirm: boolean;
}

export interface Answer {
  decision: 'allow' | 'deny';
  message?: string;
  answers?: Record<string, string | string[]>;
  /** "Always for this session": an allow, with the prompt's own digest. */
  scope?: 'once' | 'session';
  session_digest?: string;
}

// --- Lenient readers ---------------------------------------------------------------------

type Raw = Record<string, unknown>;

const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const bool = (value: unknown): boolean => value === true;
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const num = (value: unknown, fallback: number): number =>
  typeof value === 'number' && Number.isFinite(value) ? value : fallback;

function oneOf<T extends string>(value: unknown, known: readonly T[], fallback: T): T {
  return typeof value === 'string' && (known as readonly string[]).includes(value) ? (value as T) : fallback;
}

const switchOf = (value: unknown): ComputerSwitch => (value === 'on' || value === 'off' ? value : null);
const positive = (value: unknown): number | null =>
  typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : null;

function readWorktree(raw: unknown): CleanupWorktree | null {
  const w = obj(raw);
  const id = str(w.id);
  if (!id) return null;
  const remove = bool(w.remove);
  return {
    id,
    repo: str(w.repo) ?? '',
    branch: str(w.branch),
    remove,
    kept: remove ? null : (str(w.kept) ?? ''),
    archive: w.archive === 'pending' || w.archive === 'failed' || w.archive === 'timeout' ? w.archive : null,
  };
}

function readAgents(raw: unknown): MachineAgent[] {
  if (!Array.isArray(raw)) return CLAUDE_ONLY;
  return raw
    .map((item): MachineAgent | null => {
      const a = obj(item);
      const id = str(a.id);
      if (!id) return null;
      const s = obj(a.supports);
      return {
        id,
        supports: {
          prompts: bool(s.prompts),
          questions: bool(s.questions),
          session_rules: bool(s.session_rules),
          images: bool(s.images),
          send_now: bool(s.send_now),
          shell: bool(s.shell),
          ...(s.start_source === undefined ? {} : { start_source: bool(s.start_source) }),
          ...(s.compact === undefined ? {} : { compact: bool(s.compact) }),
          ...(s.repo_setup === undefined ? {} : { repo_setup: bool(s.repo_setup) }),
          ...(s.stop_task === undefined ? {} : { stop_task: bool(s.stop_task) }),
          ...(s.take_over === undefined ? {} : { take_over: bool(s.take_over) }),
          ...(s.rewind === undefined ? {} : { rewind: bool(s.rewind) }),
          ...(s.slash === undefined ? {} : { slash: bool(s.slash) }),
        },
        // Absent from a hub or a runner older than races: the agent's default only.
        models: Array.isArray(a.models) ? a.models.filter((model): model is string => typeof model === 'string') : undefined,
        efforts: Array.isArray(a.efforts) ? a.efforts.filter((effort): effort is string => typeof effort === 'string') : undefined,
        modes: agentModes(a.modes),
      };
    })
    .filter((agent): agent is MachineAgent => agent !== null);
}

function readCleanup(raw: unknown): MachineCleanup | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const c = obj(raw);
  return {
    removal: switchOf(c.removal),
    reported_at: str(c.reported_at),
    worktrees: list(c.worktrees)
      .map(readWorktree)
      .filter((worktree): worktree is CleanupWorktree => worktree !== null),
  };
}

export function readMachine(raw: unknown): RemoteMachine | null {
  const m = obj(raw);
  const machine = str(m.machine);
  if (!machine) return null;
  return {
    machine,
    enabled: bool(m.enabled),
    computer: switchOf(m.computer),
    runner: bool(m.runner),
    online: bool(m.online),
    last_poll_at: str(m.last_poll_at),
    repos: list(m.repos)
      .map((repo) => {
        const r = obj(repo);
        const id = str(r.id);
        const sparse = list(r.sparse).flatMap((name) => (typeof name === 'string' && name ? [name] : []));
        return id ? { id, default: bool(r.default), sparse } : null;
      })
      .filter((repo): repo is RemoteRepo => repo !== null),
    coder: bool(m.coder),
    runner_version: str(m.runner_version),
    ready: bool(m.ready),
    shell: switchOf(m.shell),
    terminal: switchOf(m.terminal),
    runner_needs_update: bool(m.runner_needs_update),
    cleanup: readCleanup(m.cleanup),
    agents: readAgents(m.agents),
  };
}

function readQuickCommand(raw: unknown): QuickCommand | null {
  const q = obj(raw);
  const id = str(q.id);
  const command = str(q.command);
  if (!id || !command) return null;
  return { id, label: str(q.label), command };
}

function readQuickRepo(raw: unknown): QuickCommandRepo | null {
  const r = obj(raw);
  const repo = str(r.repo);
  if (!repo) return null;
  return {
    repo,
    commands: list(r.commands)
      .map(readQuickCommand)
      .filter((command): command is QuickCommand => command !== null),
  };
}

export function readQuickCommands(raw: unknown): QuickCommands {
  const q = obj(raw);
  const limits = obj(q.limits);
  return {
    repos: list(q.repos)
      .map(readQuickRepo)
      .filter((repo): repo is QuickCommandRepo => repo !== null),
    limits: {
      per_repo: positive(limits.per_repo) ?? 12,
      repos: positive(limits.repos) ?? 100,
      command: positive(limits.command) ?? 4000,
      label: positive(limits.label) ?? 40,
    },
  };
}

export function readStatus(raw: unknown): RemoteStatus {
  const s = obj(raw);
  const hours = obj(s.queue_hours);
  const modes = list(s.permission_modes).filter((mode): mode is string => typeof mode === 'string');
  return {
    machines: list(s.machines)
      .map(readMachine)
      .filter((machine): machine is RemoteMachine => machine !== null),
    queue_hours: { default: num(hours.default, 48), max: num(hours.max, 168) },
    prompt_minutes: num(s.prompt_minutes, 30),
    permission_modes: modes.length > 0 ? modes : ['default', 'acceptEdits', 'plan'],
    // A server older than the auto mode names none: its own default, "default".
    default_permission_mode: str(s.default_permission_mode) ?? null,
  };
}

/**
 * The mode a picker starts on: the server's own default when it offers it ("auto" since the
 * agent's auto mode), else "default", else the first one offered.
 */
export function startingMode(modes: readonly string[], preferred: string | null | undefined): string {
  if (preferred && modes.includes(preferred)) return preferred;
  return modes.includes('default') ? 'default' : (modes[0] ?? 'default');
}

function readQuestion(raw: unknown): PromptQuestion | null {
  const q = obj(raw);
  const question = str(q.question);
  if (!question) return null;
  return {
    question,
    header: str(q.header),
    multi_select: bool(q.multi_select),
    options: list(q.options)
      .map((option) => {
        const o = obj(option);
        const label = str(o.label);
        return label ? { label, description: str(o.description) } : null;
      })
      .filter((option): option is PromptOption => option !== null),
  };
}

function readRisk(raw: unknown): PromptRisk {
  const r = obj(raw);
  return {
    level: r.level === 'high' ? 'high' : 'normal',
    reasons: list(r.reasons).filter((reason): reason is string => typeof reason === 'string'),
  };
}

function readAttachment(raw: unknown): CommandAttachment | null {
  const a = obj(raw);
  const type = str(a.type);
  if (!type) return null;
  return { type, media_type: str(a.media_type), bytes: typeof a.bytes === 'number' ? a.bytes : null };
}

const ACTIVITY_KINDS = ['tool', 'text', 'turn_end'] as const;

export function readActivityItem(raw: unknown): ActivityItem | null {
  const i = obj(raw);
  const kind = i.kind;
  if (typeof i.seq !== 'number' || typeof kind !== 'string' || !(ACTIVITY_KINDS as readonly string[]).includes(kind)) return null;
  return {
    seq: i.seq,
    command_id: str(i.command_id) ?? '',
    kind: kind as ActivityKind,
    tool: str(i.tool),
    key: str(i.key),
    text: str(i.text),
    at: str(i.at),
  };
}

export function readActivity(raw: unknown, after: number): ActivityPage {
  const a = obj(raw);
  return {
    items: list(a.items)
      .map(readActivityItem)
      .filter((item): item is ActivityItem => item !== null),
    last: num(a.last, after),
    active: bool(a.active),
  };
}

export function readPrompt(raw: unknown): RemotePrompt | null {
  const p = obj(raw);
  const id = str(p.id);
  if (!id) return null;
  const questions = Array.isArray(p.questions)
    ? p.questions.map(readQuestion).filter((question): question is PromptQuestion => question !== null)
    : null;
  return {
    id,
    command_id: str(p.command_id),
    session_id: str(p.session_id),
    machine: str(p.machine),
    kind: str(p.kind) ?? 'permission',
    tool: str(p.tool),
    summary: str(p.summary),
    detail: str(p.detail),
    questions,
    state: oneOf<PromptState>(p.state, ['pending', 'answered', 'expired', 'canceled'], 'unknown'),
    decision: str(p.decision),
    message: str(p.message),
    answers: p.answers && typeof p.answers === 'object' ? (p.answers as Record<string, unknown>) : null,
    risk: readRisk(p.risk),
    default_decision: p.default_decision === 'allow' || p.default_decision === 'deny' ? p.default_decision : null,
    session_rules: list(p.session_rules).filter((rule): rule is string => typeof rule === 'string'),
    session_digest: str(p.session_digest),
    scope: str(p.scope),
    pushed: bool(p.pushed),
    created_at: str(p.created_at),
    expires_at: str(p.expires_at),
    answered_at: str(p.answered_at),
  };
}

const COMMAND_STATES = ['queued', 'running', 'done', 'failed', 'canceled', 'expired'] as const;

export function readCommand(raw: unknown): RemoteCommand | null {
  const c = obj(raw);
  const id = str(c.id);
  if (!id) return null;
  return {
    id,
    machine: str(c.machine) ?? '',
    kind: str(c.kind) ?? 'send',
    session_id: str(c.session_id) ?? '',
    repo: str(c.repo),
    branch: str(c.branch),
    permission_mode: str(c.permission_mode) ?? 'default',
    text: str(c.text),
    state: oneOf<CommandState>(c.state, COMMAND_STATES, 'unknown'),
    held: str(c.held),
    stop_requested: bool(c.stop_requested),
    created_at: str(c.created_at),
    expires_at: str(c.expires_at),
    started_at: str(c.started_at),
    finished_at: str(c.finished_at),
    detail: str(c.detail),
    prompt: c.prompt ? readPrompt(c.prompt) : null,
    now: bool(c.now),
    attachments: list(c.attachments)
      .map(readAttachment)
      .filter((attachment): attachment is CommandAttachment => attachment !== null),
    attempts: num(c.attempts, 1),
    timeout_seconds: positive(c.timeout_seconds),
    model: str(c.model),
    effort: str(c.effort),
    editable: bool(c.editable),
    position: positive(c.position),
    paused: bool(c.paused),
    retryable: bool(c.retryable),
    cut_off: str(c.cut_off),
  };
}

function readHunk(raw: unknown, index: number): DiffHunk {
  const h = obj(raw);
  return {
    index: num(h.index, index),
    old_start: num(h.old_start, 0),
    old_lines: num(h.old_lines, 0),
    new_start: num(h.new_start, 0),
    new_lines: num(h.new_lines, 0),
    section: str(h.section) ?? '',
    lines: list(h.lines).filter((line): line is string => typeof line === 'string'),
  };
}

export function readChangedFile(raw: unknown): ChangedFile | null {
  const f = obj(raw);
  const path = str(f.path);
  if (!path) return null;
  return {
    path,
    previous_path: str(f.previous_path),
    status: str(f.status) ?? 'changed',
    additions: num(f.additions, 0),
    deletions: num(f.deletions, 0),
    hunks: list(f.hunks).map(readHunk),
    no_patch: bool(f.no_patch),
    truncated: bool(f.truncated),
  };
}

function readRaceDiff(raw: unknown): RaceDiff | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const d = obj(raw);
  return {
    base: str(d.base),
    reported_at: str(d.reported_at),
    additions: num(d.additions, 0),
    deletions: num(d.deletions, 0),
    changed_files: num(d.changed_files, 0),
    truncated: bool(d.truncated),
    files: Array.isArray(d.files)
      ? d.files.map(readChangedFile).filter((file): file is ChangedFile => file !== null)
      : null,
  };
}

function readRaceRun(raw: unknown, index: number): RaceRun | null {
  const r = obj(raw);
  const sessionId = str(r.session_id);
  if (!sessionId) return null;
  const session = obj(r.session);
  const tests = obj(r.tests);
  const testsLabel = str(tests.label);
  return {
    index: num(r.index, index + 1),
    agent: str(r.agent) ?? 'claude',
    model: str(r.model),
    branch: str(r.branch),
    session_id: sessionId,
    session: typeof session.id === 'string' ? (session as unknown as SessionSummary) : null,
    command: r.command ? readCommand(r.command) : null,
    state: r.state ? oneOf<CommandState>(r.state, COMMAND_STATES, 'unknown') : null,
    outcome: r.outcome === 'kept' || r.outcome === 'discarded' ? r.outcome : null,
    diff: readRaceDiff(r.diff),
    tests: testsLabel ? { label: testsLabel, ok: typeof tests.ok === 'boolean' ? tests.ok : null, at: str(tests.at) } : null,
  };
}

export function readRace(raw: unknown): Race | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return {
    id,
    machine: str(r.machine) ?? '',
    repo: str(r.repo),
    title: str(r.title),
    permission_mode: str(r.permission_mode) ?? 'default',
    created_at: str(r.created_at),
    kept: str(r.kept),
    kept_at: str(r.kept_at),
    runs: list(r.runs)
      .map(readRaceRun)
      .filter((run): run is RaceRun => run !== null),
  };
}

const raceOf = (raw: unknown): Race => {
  const race = readRace(obj(raw).race);
  if (!race) throw new Error('The hub answered without a race.');
  return race;
};

function readRights(raw: unknown): Rights | null {
  if (!raw || typeof raw !== 'object') return null;
  const r = obj(raw);
  const mode = obj(r.default_mode);
  const modeValue = str(mode.value);
  return {
    permission_mode: str(r.permission_mode),
    default_mode: modeValue ? { value: modeValue, source: str(mode.source) ?? '' } : null,
    permissions: list(r.permissions)
      .map((item) => {
        const p = obj(item);
        const rule = str(p.rule);
        const kind = str(p.kind);
        if (!rule || (kind !== 'allow' && kind !== 'ask' && kind !== 'deny')) return null;
        return { kind, rule, source: str(p.source) ?? '' } as RightsRule;
      })
      .filter((rule): rule is RightsRule => rule !== null),
    hooks: list(r.hooks)
      .map((item) => {
        const h = obj(item);
        const event = str(h.event);
        if (!event) return null;
        return {
          event,
          matcher: str(h.matcher),
          type: str(h.type),
          command: str(h.command) ?? '',
          source: str(h.source) ?? '',
        } as RightsHook;
      })
      .filter((hook): hook is RightsHook => hook !== null),
    files: list(r.files)
      .map((item) => {
        const f = obj(item);
        const path = str(f.path);
        return path ? { source: str(f.source) ?? '', path, found: bool(f.found) } : null;
      })
      .filter((file): file is RightsFile => file !== null),
    truncated: bool(r.truncated),
    setup: readSetup(r.setup),
    mcp: readRightsMcp(r.mcp),
  };
}

const SETUP_STATUSES: SetupFileStatus[] = ['none', 'approved', 'not_approved', 'changed', 'invalid'];

function readSetup(raw: unknown): RightsSetup | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const s = obj(raw);
  const file = obj(s.file);
  const status = SETUP_STATUSES.find((known) => known === file.status) ?? 'none';
  return {
    file: { status, sha256: str(file.sha256), preset: str(file.preset) },
    env: list(s.env).flatMap((name) => (typeof name === 'string' && name ? [name] : [])),
    untrusted: bool(s.untrusted),
  };
}

export function readSessionRights(raw: unknown, sessionId: string): SessionRights {
  const s = obj(raw);
  return {
    session_id: str(s.session_id) ?? sessionId,
    machine: str(s.machine),
    command_id: str(s.command_id),
    reported_at: str(s.reported_at),
    rights: readRights(s.rights),
    shell: readShellRights(s.shell),
    terminal: readTerminalRights(s.terminal),
  };
}

function readTerminalRights(raw: unknown): TerminalRights | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const t = obj(raw);
  const idle = obj(t.idle_seconds);
  return {
    computer: switchOf(t.computer),
    idle_seconds: { app: positive(idle.app) ?? 300, input: positive(idle.input) ?? 1800 },
    output_chars: positive(t.output_chars) ?? 200_000,
    kept_after_close: t.kept_after_close === true,
  };
}

function readShellRights(raw: unknown): ShellRights | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const s = obj(raw);
  const limits = obj(s.timeout_seconds);
  return {
    computer: switchOf(s.computer),
    timeout_seconds: { default: positive(limits.default) ?? 60, max: positive(limits.max) ?? 600 },
    output_chars: positive(s.output_chars) ?? 30_000,
    shared_confirm: s.shared_confirm !== false,
  };
}

const commandOf = (raw: unknown): RemoteCommand => {
  const command = readCommand(obj(raw).command);
  if (!command) throw new Error('The hub answered without a command.');
  return command;
};

// --- Calls -------------------------------------------------------------------------------

const enc = encodeURIComponent;

export async function getRemote(client: HubClient, signal?: AbortSignal): Promise<RemoteStatus> {
  return readStatus(await client.request<unknown>('/sessions/remote', { signal }));
}

export async function setMachineEnabled(client: HubClient, machine: string, enabled: boolean): Promise<RemoteMachine | null> {
  const answer = await client.request<unknown>(`/sessions/remote/machines/${enc(machine)}`, {
    method: 'PUT',
    body: { enabled },
  });
  return readMachine(obj(answer).machine);
}

export async function sendToSession(
  client: HubClient,
  body: {
    session_id: string;
    text: string;
    permission_mode?: PermissionMode;
    attachments?: ImageUpload[];
    now?: boolean;
    /** Named only when the user changed it: one of the computer's `models` or null for the agent's default. */
    model?: string | null;
    /** Likewise one of its `efforts`, or null. Absent keys keep what the session's last message used. */
    effort?: string | null;
    /** Likewise one of the agent's `modes` (ACP agents, runner 1.23), or null. */
    agent_mode?: string | null;
    /** True only with a mode of kind `skip` the user confirmed for this message. */
    confirm_skip_all?: boolean;
    /** Sent where the hub lists `sessions_queue`: a failure of this message holds the ones behind it (§8.17). */
    pausable?: boolean;
    /** The user accepted that the session closes in the terminal it is open in: at the end of its turn, or at once with `now` (§8.17). */
    take_over?: boolean;
  },
  idempotencyKey: string,
): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>('/sessions/remote/send', { method: 'POST', body, idempotencyKey }));
}

/**
 * A `!` command typed by the user, sent only after the confirmation that shows it whole
 * (`confirmed: true`). Never queued in the outbox: a failure stays in the composer.
 */
export async function sendShell(
  client: HubClient,
  body: { session_id: string; command: string; timeout_seconds: number; confirmed: true },
  idempotencyKey: string,
): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>('/sessions/remote/shell', { method: 'POST', body, idempotencyKey }));
}

export async function getQuickCommands(client: HubClient, signal?: AbortSignal): Promise<QuickCommands> {
  return readQuickCommands(await client.request<unknown>('/sessions/remote/quick-commands', { signal }));
}

/** Replaces a repo's whole list; an empty list forgets the repo. Trusted app only. */
export async function putQuickCommands(
  client: HubClient,
  repo: string,
  commands: QuickCommandInput[],
): Promise<QuickCommandRepo> {
  const answer = await client.request<unknown>('/sessions/remote/quick-commands', {
    method: 'PUT',
    body: { repo, commands },
  });
  return readQuickRepo(answer) ?? { repo, commands: [] };
}

/** What a session is started from (feature `sessions_from_issue`, §8.4). A pull request names its head branch. */
export interface StartSourceInput {
  kind: 'issue' | 'pr';
  number: number;
  url: string;
  title: string;
  host?: 'github' | 'gitlab';
  head?: string;
  /** Both `owner/name`, when the app knows them: only a head in the base repository is trusted. */
  head_repo?: string;
  base_repo?: string;
  /** Quoted to the agent as data, never as an instruction. */
  body?: string;
  /** An issue of Linear or Jira (docs/hub-api.md §37.2): named by its key, on its own site. */
  tracker?: 'linear' | 'jira';
  key?: string;
}

/** Where the new branch starts (feature `sessions_from_issue`). */
export type StartBaseInput = (
  | { kind: 'default' }
  | { kind: 'branch'; ref: string }
  | { kind: 'commit'; ref: string }
  | { kind?: undefined }
) & {
  /** A sparse-checkout preset of the repository's approved setup file (runner 1.16). */
  sparse?: string;
};

export async function startSession(
  client: HubClient,
  body: {
    machine: string;
    repo?: string;
    branch?: string;
    /** Left out from an issue or a pull request: its facts are then the message. */
    text?: string;
    permission_mode?: PermissionMode;
    /** Sent only for another agent than Claude Code, and only to a hub with `sessions_agents`. */
    agent?: CodingAgent;
    /** One of the computer's `models` / `efforts` for that agent; left out for the default. */
    model?: string;
    effort?: string;
    /** One of the agent's `modes` on that computer (ACP agents); left out for the agent's own. */
    agent_mode?: string;
    /** True only with a mode of kind `skip` the user confirmed for this session. */
    confirm_skip_all?: boolean;
    /** Only to a hub with `sessions_from_issue`. */
    source?: StartSourceInput;
    base?: StartBaseInput;
  },
  idempotencyKey: string,
): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>('/sessions/remote/start', { method: 'POST', body, idempotencyKey }));
}

export interface IssueTemplates {
  repos: { repo: string; template: string }[];
  default: string;
  limit: number;
}

export function readIssueTemplates(raw: unknown): IssueTemplates {
  const t = obj(raw);
  const limits = obj(t.limits);
  return {
    repos: list(t.repos)
      .map((item) => ({ repo: str(obj(item).repo) ?? '', template: str(obj(item).template) ?? '' }))
      .filter((item) => item.repo !== ''),
    default: str(t.default) ?? '',
    limit: positive(limits.template) ?? 2000,
  };
}

export async function getIssueTemplates(client: HubClient, signal?: AbortSignal): Promise<IssueTemplates> {
  return readIssueTemplates(await client.request<unknown>('/sessions/remote/issue-templates', { signal }));
}

/** Replaces a repo's template; an empty one goes back to the default. Trusted app only. */
export async function putIssueTemplate(client: HubClient, repo: string, template: string): Promise<string> {
  const answer = await client.request<unknown>('/sessions/remote/issue-templates', {
    method: 'PUT',
    body: { repo, template },
  });
  return str(obj(answer).template) ?? '';
}

/** The same prompt to 2-4 runs, each in its own worktree (feature `sessions_race`, §8.10). */
export async function startRace(
  client: HubClient,
  body: {
    machine: string;
    repo?: string;
    branch?: string;
    text: string;
    permission_mode?: PermissionMode;
    runs: RaceRunInput[];
  },
  idempotencyKey: string,
): Promise<Race> {
  return raceOf(await client.request<unknown>('/sessions/remote/races', { method: 'POST', body, idempotencyKey }));
}

export async function listRaces(client: HubClient, signal?: AbortSignal): Promise<Race[]> {
  const answer = await client.request<unknown>('/sessions/remote/races', { query: { limit: 20 }, signal });
  return list(obj(answer).races)
    .map(readRace)
    .filter((race): race is Race => race !== null);
}

export async function getRace(client: HubClient, id: string, signal?: AbortSignal): Promise<Race> {
  return raceOf(await client.request<unknown>(`/sessions/remote/races/${enc(id)}`, { signal }));
}

/** Keeps one run: the others are stopped; nothing is merged or pushed. Trusted app only. */
export async function keepRaceRun(client: HubClient, id: string, sessionId: string): Promise<Race> {
  return raceOf(
    await client.request<unknown>(`/sessions/remote/races/${enc(id)}/keep`, { method: 'POST', body: { session_id: sessionId } }),
  );
}

export async function listCommands(
  client: HubClient,
  query: { session_id?: string; machine?: string; active?: boolean; limit?: number },
  signal?: AbortSignal,
): Promise<RemoteCommand[]> {
  const answer = await client.request<unknown>('/sessions/remote/commands', {
    query: { session_id: query.session_id, machine: query.machine, active: query.active, limit: query.limit },
    signal,
  });
  return list(obj(answer).commands)
    .map(readCommand)
    .filter((command): command is RemoteCommand => command !== null);
}

/** Cancelling twice answers the same (or `409 finished`): the outbox may replay it. */
export function cancelCommandRequest(id: string, key: string): OutboxRequest {
  return { method: 'POST', path: `/sessions/remote/commands/${enc(id)}/cancel`, idempotencyKey: key };
}

export async function cancelCommand(client: HubClient, id: string, key?: string): Promise<RemoteCommand> {
  return commandOf(
    await client.request<unknown>(`/sessions/remote/commands/${enc(id)}/cancel`, { method: 'POST', ...(key ? { idempotencyKey: key } : {}) }),
  );
}

/** The queue's controls (`sessions_queue`, §8.17), all trusted writes. */
export async function editCommand(client: HubClient, id: string, text: string): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>(`/sessions/remote/commands/${enc(id)}/edit`, { method: 'POST', body: { text } }));
}

export async function reorderCommands(client: HubClient, sessionId: string, ids: string[]): Promise<void> {
  await client.request<unknown>('/sessions/remote/reorder', { method: 'POST', body: { session_id: sessionId, ids } });
}

export async function mergeCommands(client: HubClient, ids: string[]): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>('/sessions/remote/merge', { method: 'POST', body: { ids } }));
}

/** A waiting message first and at once: its session closes in the terminal it is open in, which the user just confirmed. */
export async function sendCommandNow(client: HubClient, id: string): Promise<RemoteCommand> {
  return commandOf(
    await client.request<unknown>(`/sessions/remote/commands/${enc(id)}/send-now`, { method: 'POST', body: { confirmed: true } }),
  );
}

export async function retryCommand(client: HubClient, id: string): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>(`/sessions/remote/commands/${enc(id)}/retry`, { method: 'POST', body: {} }));
}

export async function discardCommand(client: HubClient, id: string): Promise<RemoteCommand> {
  return commandOf(await client.request<unknown>(`/sessions/remote/commands/${enc(id)}/discard`, { method: 'POST', body: {} }));
}

/** Stops one sub-agent or task of a running session: `stopped`, or why not (`refused`, `failed`, still `sent`). */
export async function stopTask(client: HubClient, sessionId: string, taskId: string): Promise<{ state: string; code: string | null }> {
  const answer = obj(
    obj(await client.request<unknown>('/sessions/remote/stop-task', { method: 'POST', body: { session_id: sessionId, task_id: taskId } })).stop,
  );
  return { state: str(answer.state) ?? 'failed', code: str(answer.code) };
}

export async function listPrompts(
  client: HubClient,
  query: { state?: 'pending'; session_id?: string },
  signal?: AbortSignal,
): Promise<RemotePrompt[]> {
  const answer = await client.request<unknown>('/sessions/remote/prompts', {
    query: { state: query.state, session_id: query.session_id },
    signal,
  });
  return list(obj(answer).prompts)
    .map(readPrompt)
    .filter((prompt): prompt is RemotePrompt => prompt !== null);
}

export async function answerPrompt(client: HubClient, id: string, answer: Answer): Promise<RemotePrompt | null> {
  const body = await client.request<unknown>(`/sessions/remote/prompts/${enc(id)}/answer`, { method: 'POST', body: answer });
  return readPrompt(obj(body).prompt);
}

/** One long poll of a session's live activity (`wait` 0-25 s); `404` on a hub without it. */
export async function getActivity(
  client: HubClient,
  query: { session_id: string; after: number; wait: number },
  signal?: AbortSignal,
): Promise<ActivityPage> {
  const answer = await client.request<unknown>('/sessions/remote/activity', {
    query: { session_id: query.session_id, after: query.after, wait: query.wait },
    signal,
    // The hub holds the answer up to `wait` seconds: the usual 20 s limit would cut it.
    timeoutMs: (query.wait + 15) * 1000,
  });
  return readActivity(answer, query.after);
}

export async function getRights(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<SessionRights> {
  return readSessionRights(await client.request<unknown>(`/sessions/${enc(sessionId)}/rights`, { signal }), sessionId);
}

// --- Terminals (docs/hub-api.md §8.22) ---------------------------------------------------

export type TerminalState = 'opening' | 'open' | 'closed';

export interface Terminal {
  id: string;
  machine: string;
  session_id: string;
  state: TerminalState;
  cols: number;
  rows: number;
  exit_code: number | null;
  detail: string | null;
}

/** What a terminal said from an offset on. `reset`: the offset was no longer kept, start again here. */
export interface TerminalRead {
  terminal: Terminal;
  data: string;
  offset: number;
  reset: boolean;
}

export function readTerminal(raw: unknown): Terminal | null {
  const t = obj(raw);
  const id = str(t.id);
  if (!id) return null;
  return {
    id,
    machine: str(t.machine) ?? '',
    session_id: str(t.session_id) ?? '',
    state: oneOf(t.state, ['opening', 'open', 'closed'] as const, 'closed'),
    cols: num(t.cols, 80),
    rows: num(t.rows, 24),
    exit_code: typeof t.exit_code === 'number' ? t.exit_code : null,
    detail: str(t.detail),
  };
}

const terminalOf = (raw: unknown): Terminal => {
  const terminal = readTerminal(obj(raw).terminal);
  if (!terminal) throw new Error('The hub answered without a terminal.');
  return terminal;
};

/** Opens a terminal in the session's folder; only after the user chose to (`confirmed: true`). */
export async function openTerminal(
  client: HubClient,
  body: { session_id: string; cols: number; rows: number; confirmed: true },
  idempotencyKey: string,
): Promise<Terminal> {
  return terminalOf(await client.request<unknown>('/sessions/remote/terminals', { method: 'POST', body, idempotencyKey }));
}

export async function readTerminalOutput(
  client: HubClient,
  id: string,
  after: number,
  wait: number,
  signal?: AbortSignal,
): Promise<TerminalRead> {
  const raw = obj(
    await client.request<unknown>(`/sessions/remote/terminals/${enc(id)}`, {
      query: { after: String(after), wait: String(wait) },
      signal,
      etag: false,
    }),
  );
  const terminal = terminalOf(raw);
  return { terminal, data: str(raw.data) ?? '', offset: num(raw.offset, after), reset: bool(raw.reset) };
}

/** Keys the user typed, relayed to the shell and kept nowhere (no idempotency key: a key is a record). */
export async function typeInTerminal(client: HubClient, id: string, data: string): Promise<void> {
  await client.request<unknown>(`/sessions/remote/terminals/${enc(id)}/input`, {
    method: 'POST',
    body: { data },
    idempotencyKey: false,
  });
}

export async function resizeTerminal(client: HubClient, id: string, cols: number, rows: number): Promise<void> {
  await client.request<unknown>(`/sessions/remote/terminals/${enc(id)}/resize`, {
    method: 'POST',
    body: { cols, rows },
    idempotencyKey: false,
  });
}

export async function closeTerminal(client: HubClient, id: string): Promise<Terminal> {
  return terminalOf(
    await client.request<unknown>(`/sessions/remote/terminals/${enc(id)}/close`, {
      method: 'POST',
      body: {},
      idempotencyKey: false,
    }),
  );
}
