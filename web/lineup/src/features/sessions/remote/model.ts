/** What the remote screens say about a computer, a command or a prompt: pure functions, tested alone. */

import { isHubError } from '../../../api/errors';
import { CLAUDE_ONLY } from '../../../api/sessionsRemote';
import type {
  ActivityItem,
  AgentMode,
  AgentSupports,
  CodingAgent,
  MachineAgent,
  PermissionMode,
  PromptQuestion,
  QuickCommand,
  QuickCommandInput,
  QuickCommandLimits,
  RemoteCommand,
  RemoteMachine,
  RemotePrompt,
} from '../../../api/sessionsRemote';
import { PasskeyCancelled } from '../../../auth/passkey';
import { commonCopy, errorMessage } from '../../../shared/copy';
import { agoAge, parseInstant } from '../../../shared/format';
import { remoteCopy } from './copy';
import { terminalCopy } from './terminalCopy';

/** The hub's own code (`remote_off`, `no_passkey`…), which the shared error type may not know. */
export function serverCode(error: unknown): string | null {
  if (!isHubError(error)) return null;
  const raw = error.body?.code;
  return typeof raw === 'string' ? raw : error.code;
}

/** A refusal of §8.4 in plain words. */
export function remoteErrorText(error: unknown): string {
  if (error instanceof PasskeyCancelled) return remoteCopy.error.passkeyCancelled;
  if (!isHubError(error)) return commonCopy.error.unknown;
  const copy = remoteCopy.error;
  switch (serverCode(error)) {
    case 'untrusted_pairing':
      return copy.untrustedPairing;
    case 'no_passkey':
      return copy.noPasskey;
    case 'passkey_required':
      return copy.passkeyRequired;
    case 'remote_off':
      return copy.remoteOff;
    case 'no_runner':
      return copy.noRunner;
    case 'computer_off':
      return copy.computerOff;
    case 'no_repo':
      return copy.noRepo;
    case 'finished':
      return copy.finished;
    case 'answered':
      return copy.answered;
    case 'expired':
      return copy.expired;
    case 'canceled':
      return copy.canceled;
    case 'shell_off':
      return copy.shellOff;
    case 'terminal_off':
      return terminalCopy.offHere;
    case 'terminal_closed':
      return terminalCopy.closed;
    case 'too_many_terminals':
      return terminalCopy.tooMany;
    case 'agent_unavailable':
      return copy.agentUnavailable;
    case 'agent_unsupported':
      return copy.agentUnsupported;
  }
  if (error.code === 'invalid') {
    if (error.field === 'command') return copy.shellCommand;
    if (error.field === 'timeout_seconds') return copy.shellTimeout;
    if (error.field === 'confirmed') return copy.shellConfirmed;
    if (error.field === 'repo') return copy.repo;
    if (error.field === 'branch') return copy.branch;
    if (error.field === 'answers') return copy.answers;
    if (error.field?.startsWith('attachments')) return copy.image;
    if (promptChanged(error)) return copy.sessionChanged;
  }
  return errorMessage(error);
}

/** A "for this session" answer the hub refused because the prompt's rules are not the ones shown. */
export function promptChanged(error: unknown): boolean {
  return isHubError(error, 'invalid') && (error.field === 'scope' || error.field === 'session_digest');
}

/** Whether a runner's version is at least `wanted` ("1.1"), by dotted numbers; null is an old runner. */
export function versionAtLeast(version: string | null, wanted: string): boolean {
  if (!version) return false;
  const have = version.split('.').map((part) => Number.parseInt(part, 10) || 0);
  const want = wanted.split('.').map((part) => Number.parseInt(part, 10) || 0);
  for (let i = 0; i < Math.max(have.length, want.length); i += 1) {
    const a = have[i] ?? 0;
    const b = want[i] ?? 0;
    if (a !== b) return a > b;
  }
  return true;
}

/** The runner that takes images and "send now" (#405). */
export const RUNNER_WITH_IMAGES = '1.1';

/** What the card preselects: the hub's word, else Deny on a risky prompt. */
export function defaultDecision(prompt: RemotePrompt): 'allow' | 'deny' {
  return prompt.default_decision ?? (prompt.risk.level === 'high' ? 'deny' : 'allow');
}

/** Whether "Always for this session" is offered: a permission with rules and their digest. */
export function offersSessionScope(prompt: RemotePrompt): boolean {
  return prompt.kind === 'permission' && prompt.session_rules.length > 0 && Boolean(prompt.session_digest);
}

// --- Images ------------------------------------------------------------------------------

export const IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'] as const;
export const MAX_IMAGES = 4;
export const MAX_IMAGE_BYTES = 3_750_000;

/** The image type its own first bytes say, as the hub reads it; null for anything else. */
export function sniffImage(bytes: Uint8Array): string | null {
  const at = (i: number) => bytes[i] ?? -1;
  const ascii = (from: number, text: string) => [...text].every((ch, i) => at(from + i) === ch.charCodeAt(0));
  if (at(0) === 0x89 && ascii(1, 'PNG')) return 'image/png';
  if (at(0) === 0xff && at(1) === 0xd8 && at(2) === 0xff) return 'image/jpeg';
  if (ascii(0, 'GIF8')) return 'image/gif';
  if (ascii(0, 'RIFF') && ascii(8, 'WEBP')) return 'image/webp';
  return null;
}

/** Why an image cannot go, or null: its real type, its size, and the type it claims. */
export function imageProblem(name: string, claimed: string, bytes: Uint8Array): string | null {
  const copy = remoteCopy.composer;
  const real = sniffImage(bytes);
  if (!real || (claimed && claimed !== real)) return copy.notImage(name);
  if (bytes.length > MAX_IMAGE_BYTES) return copy.tooBig(name);
  return null;
}

export function base64Of(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

// --- Live activity -----------------------------------------------------------------------

/**
 * The items of a session's live activity merged with a new page: by `seq`, a text replacing
 * the one shown under its key, and only the newest command's.
 */
export function mergeActivity(shown: readonly ActivityItem[], page: readonly ActivityItem[]): ActivityItem[] {
  const bySeq = new Map<number, ActivityItem>();
  for (const item of [...shown, ...page]) bySeq.set(item.seq, item);
  const ordered = [...bySeq.values()].sort((a, b) => a.seq - b.seq);
  const newest = ordered.at(-1)?.command_id;
  const latestOfKey = new Map<string, number>();
  for (const item of ordered) if (item.kind === 'text' && item.key) latestOfKey.set(item.key, item.seq);
  return ordered.filter(
    (item) => item.command_id === newest && (item.kind !== 'text' || !item.key || latestOfKey.get(item.key) === item.seq),
  );
}

export interface LiveView {
  tools: ActivityItem[];
  text: string | null;
  /** Null while the turn runs; the line to show once it ended. */
  ended: string | null;
}

/** What the live panel shows: the last tool lines, the reply so far, and the turn's end. */
export function liveView(items: readonly ActivityItem[], tools = 6): LiveView {
  const last = items.at(-1);
  const text = [...items].reverse().find((item) => item.kind === 'text' && item.text);
  return {
    tools: items.filter((item) => item.kind === 'tool' && item.text).slice(-tools),
    text: text?.text ?? null,
    ended: last?.kind === 'turn_end' ? (last.text ?? remoteCopy.live.turnEnded) : null,
  };
}

/** Whether a command still waits or runs. */
export function isActive(command: RemoteCommand): boolean {
  return command.state === 'queued' || command.state === 'running';
}

export function commandStateText(command: RemoteCommand): string {
  const copy = remoteCopy.command;
  switch (command.state) {
    case 'queued':
      if (command.held === 'open_in_terminal') return copy.heldTerminal;
      if (command.held === 'busy') return copy.heldBusy;
      if (command.held === 'terminal_busy') return copy.heldTerminalBusy;
      if (command.held === 'terminal_stays') return copy.heldTerminalStays;
      return copy.queued(command.machine);
    case 'running':
      return command.stop_requested ? copy.stopping : copy.running(command.machine);
    case 'done':
      return copy.done;
    case 'failed':
      return copy.failed;
    case 'canceled':
      return copy.canceled;
    case 'expired':
      return copy.expired;
    default:
      return copy.unknown;
  }
}

/** The label of a permission mode; an unknown one (a newer hub's) as the hub names it. */
export function modeLabel(mode: string): string {
  return remoteCopy.mode[mode] ?? mode;
}

/** Why a message cannot go to this computer now, or null when it can (offline still queues). */
export function sendBlocker(machine: RemoteMachine): string | null {
  const copy = remoteCopy.composer;
  if (!machine.enabled) return copy.off(machine.machine);
  if (!machine.runner) return copy.noRunner(machine.machine);
  if (machine.computer !== 'on') return copy.computerOff(machine.machine);
  return null;
}

// --- Shell commands ----------------------------------------------------------------------

/** The time limits the composer offers, in seconds; the hub takes 1-600. */
export const SHELL_TIMEOUTS = [30, 60, 120, 300, 600] as const;
export const DEFAULT_SHELL_TIMEOUT = 60;
export const MAX_SHELL_COMMAND = 4000;

/** "60 s", "2 min": whole minutes past the first as minutes, as the runner's "stopped after 60 s". */
export function limitLabel(seconds: number): string {
  const copy = remoteCopy.shell;
  return seconds > 60 && seconds % 60 === 0 ? copy.minutes(seconds / 60) : copy.seconds(seconds);
}

/** Why this computer takes no shell command now, or null when its runner said `on`. */
export function shellBlocker(machine: RemoteMachine): string | null {
  if (machine.shell === 'on') return null;
  return machine.shell === 'off' ? remoteCopy.shell.off(machine.machine) : remoteCopy.shell.unknown(machine.machine);
}

/** Why a terminal cannot open on this computer now, in words; null when it can. */
export function terminalBlocker(machine: RemoteMachine): string | null {
  if (machine.terminal === 'on') return null;
  return machine.terminal === 'off' ? terminalCopy.off(machine.machine) : terminalCopy.unknown(machine.machine);
}

/** Typing "!" first in an empty box enters shell mode, as in Claude Code; the "!" is not kept. */
export function entersShell(before: string, after: string): boolean {
  return before === '' && after.startsWith('!');
}

// --- Quick commands ----------------------------------------------------------------------

/** A quick command being edited: `id` is absent until the hub gives one. */
export interface QuickDraft {
  key: string;
  id?: string;
  label: string;
  command: string;
}

/** What a chip says: the label, else the command's first line. */
export function quickLabel(quick: { label: string | null; command: string }): string {
  return quick.label?.trim() || quick.command.split('\n')[0]!.trim();
}

export function quickDrafts(commands: readonly QuickCommand[]): QuickDraft[] {
  return commands.map((quick) => ({ key: quick.id, id: quick.id, label: quick.label ?? '', command: quick.command }));
}

export function quickInputs(drafts: readonly QuickDraft[]): QuickCommandInput[] {
  return drafts.map((draft) => ({
    ...(draft.id ? { id: draft.id } : {}),
    ...(draft.label.trim() ? { label: draft.label.trim() } : {}),
    command: draft.command.trim(),
  }));
}

/** The first row that breaks a limit, with what is wrong: the rows are named by position. */
export function quickProblem(
  drafts: readonly QuickDraft[],
  limits: Pick<QuickCommandLimits, 'command' | 'label'>,
): { index: number; field: 'label' | 'command'; text: string } | null {
  const copy = remoteCopy.quick;
  for (const [index, draft] of drafts.entries()) {
    if (draft.label.trim().length > limits.label) return { index, field: 'label', text: copy.labelTooLong(limits.label) };
    const command = draft.command.trim();
    if (!command) return { index, field: 'command', text: copy.commandEmpty };
    if (command.length > limits.command) return { index, field: 'command', text: copy.commandTooLong(limits.command) };
  }
  return null;
}

/** A refusal of the quick-commands route in words; the shell routes' wording for the rest. */
export function quickErrorText(error: unknown): string {
  if (isHubError(error)) {
    if (serverCode(error) === 'too_many') return remoteCopy.quick.tooMany;
    if (error.code === 'invalid' && error.field?.includes('label')) return remoteCopy.quick.labelInvalid;
    if (error.code === 'invalid' && error.field?.includes('command')) return remoteCopy.quick.commandInvalid;
  }
  return remoteErrorText(error);
}

/** One line on where a computer's runner stands. */
export function pollLine(machine: RemoteMachine, now: Date): string {
  const copy = remoteCopy.settings;
  const polled = parseInstant(machine.last_poll_at);
  if (!polled) return copy.neverPolled;
  return machine.online ? copy.online(agoAge(polled, now)) : copy.offline(agoAge(polled, now));
}

export function computerLine(machine: RemoteMachine): string {
  const copy = remoteCopy.settings;
  if (machine.computer === 'on') return copy.computerOn;
  if (machine.computer === 'off') return copy.computerOff;
  return copy.computerUnknown;
}

/** The computer's name as people read it: the coder has a name of its own. */
export function machineName(machine: RemoteMachine): string {
  return machine.coder ? `${machine.machine} (${remoteCopy.settings.coder})` : machine.machine;
}

/** The agents the runner drives through the Agent Client Protocol (runner 1.22), as people name them. */
const ACP_AGENT_NAMES = new Map<string, string>([
  ['gemini', 'Gemini CLI'],
  ['opencode', 'OpenCode'],
  ['copilot', 'GitHub Copilot CLI'],
  ['cursor', 'Cursor CLI'],
]);

/** A coding agent's product name; one this app does not know shows as the hub names it. */
export function agentName(agent: string | null | undefined): string {
  if (!agent || agent === 'claude') return 'Claude Code';
  if (agent === 'codex') return 'Codex';
  return ACP_AGENT_NAMES.get(agent) ?? agent;
}

/** An agent driven over ACP has no "plan" permission mode from Lineup. */
export function hasPlanMode(agent: string): boolean {
  return !ACP_AGENT_NAMES.has(agent);
}

/** Agents that may edit and run commands without asking, whatever the mode (the hub's `ACTS_UNASKED`). */
const ACTS_UNASKED: ReadonlySet<string> = new Set(['opencode', 'cursor']);

export function actsUnasked(agent: string): boolean {
  return ACTS_UNASKED.has(agent);
}

/** Whether Lineup can hold the agent to reading: plan mode, or a read-only mode of its own. */
export function canReadOnly(agent: Pick<MachineAgent, 'id' | 'modes'>): boolean {
  return hasPlanMode(agent.id) || (agent.modes ?? []).some((mode) => mode.kind === 'plan');
}

/** Who speaks in a session: "Claude" for Claude Code, the agent's own name otherwise. */
export function speakerName(agent: string | null | undefined): string {
  return !agent || agent === 'claude' ? 'Claude' : agentName(agent);
}

/** The session's agent: Claude Code on a hub without `sessions_agents` or when it says none. */
export function sessionAgent(agent: string | null | undefined, offered: boolean): CodingAgent {
  return offered && agent ? agent : 'claude';
}

/**
 * What the session's agent can do from the app on its computer: as its runner reports it, else
 * everything for Claude Code (an older hub or runner) and nothing for an agent not reported.
 */
export function agentSupports(machine: RemoteMachine | undefined, agent: CodingAgent): AgentSupports {
  const found = (machine?.agents ?? CLAUDE_ONLY).find((item) => item.id === agent);
  if (found) return found.supports;
  const none = { prompts: false, questions: false, session_rules: false, images: false, send_now: false, shell: false };
  return agent === 'claude' ? (CLAUDE_ONLY[0]?.supports ?? none) : none;
}

const RECENT_RUN_MS = 10 * 60_000;

/**
 * The session is open in a terminal, as far as the app can tell: open on its computer, and not by
 * a message sent from Lineup, whose process stays a few minutes after its turn.
 */
export function openInTerminal(open: boolean, commands: readonly RemoteCommand[], now: Date): boolean {
  if (!open) return false;
  return !commands.some((command) => {
    if (command.kind === 'shell' || command.state === 'queued') return false;
    if (command.state === 'running') return true;
    const ended = command.started_at ? parseInstant(command.finished_at) : null;
    return ended !== null && now.getTime() - ended.getTime() < RECENT_RUN_MS;
  });
}

/** The models and efforts the computer's runner offers for an agent: none for one that says none. */
export function agentPicks(
  machine: RemoteMachine | undefined,
  agent: CodingAgent,
): { models: string[]; efforts: string[]; modes: AgentMode[] } {
  const found = (machine?.agents ?? []).find((item) => item.id === agent);
  return { models: found?.models ?? [], efforts: found?.efforts ?? [], modes: found?.modes ?? [] };
}

/**
 * The agent modes to offer with a permission mode: one that edits unasked only with accept edits, one that
 * approves everything by itself (`skip`, confirmed on its own) only where the computer allows it, the others
 * with any. `auto` never stands for a mode that asks nothing. The hub refuses the rest.
 */
export function modesFor(modes: readonly AgentMode[], permission: PermissionMode): AgentMode[] {
  return modes.filter((mode) => {
    if (mode.kind === 'skip') return mode.allowed;
    if (mode.kind === 'edits') return permission === 'acceptEdits';
    return permission !== 'plan' || mode.kind === 'plan';
  });
}

/** What the user did with the mode picker: nothing, picked "the agent's own mode", or picked a mode. */
export type AgentModePick = { kind: 'none' } | { kind: 'standard' } | { kind: 'mode'; id: string };

/**
 * The confirmation of a mode that approves everything by itself, as a value bound to one message: its
 * session, text, images, permission mode and the mode. It answers a message only if all of them are still the
 * same, so it never applies to another text or session; it is dropped on a change of session and after the send.
 */
export interface SkipApproval {
  session: string;
  mode: string;
  permission: PermissionMode;
  text: string;
  attachments: string[];
}

export type AgentModeDecision =
  /** `agent_mode` absent from the body when undefined (nothing picked), null for the agent's own. */
  | { action: 'send'; agent_mode: string | null | undefined; confirm: boolean }
  | { action: 'confirm'; mode: AgentMode; approval: SkipApproval }
  | { action: 'choose-again' };

/**
 * The composer's one decision about the mode (the twin of HubKit's `AgentModeSend`): no pick sends nothing about
 * the mode, so a kept plan mode stays the hub's to keep or refuse; only an actual pick of the default sends the
 * null; a picked mode that is no longer offered blocks the send; and `confirm_skip_all` comes from an approval
 * bound to this very message, never from a skip mode being picked.
 */
export function decideAgentMode(
  offered: readonly AgentMode[],
  pick: AgentModePick,
  approval: SkipApproval | null,
  message: { session: string; text: string; attachments: string[]; permission: PermissionMode },
): AgentModeDecision {
  if (pick.kind === 'none') return { action: 'send', agent_mode: undefined, confirm: false };
  if (pick.kind === 'standard') return { action: 'send', agent_mode: null, confirm: false };
  const found = offered.find((mode) => mode.id === pick.id);
  if (!found) return { action: 'choose-again' };
  if (found.kind !== 'skip') return { action: 'send', agent_mode: found.id, confirm: false };
  const bound: SkipApproval = { ...message, mode: found.id };
  return sameApproval(approval, bound)
    ? { action: 'send', agent_mode: found.id, confirm: true }
    : { action: 'confirm', mode: found, approval: bound };
}

export function sameApproval(a: SkipApproval | null, b: SkipApproval): boolean {
  return (
    a !== null &&
    a.session === b.session &&
    a.mode === b.mode &&
    a.permission === b.permission &&
    a.text === b.text &&
    a.attachments.length === b.attachments.length &&
    a.attachments.every((item, index) => item === b.attachments[index])
  );
}

/** Whether a mode of this id is one that approves everything by itself: the app asks to confirm it each time. */
export function skipsEverything(modes: readonly AgentMode[], id: string): boolean {
  return modes.some((mode) => mode.id === id && mode.kind === 'skip');
}

/** What a message ran with, as a short line: "sonnet · High"; null when it named nothing. */
export function pickedLine(command: Pick<RemoteCommand, 'model' | 'effort' | 'agent_mode'>): string | null {
  const parts = [command.model, command.effort ? (remoteCopy.pick.efforts[command.effort] ?? command.effort) : null, command.agent_mode];
  const named = parts.filter((part): part is string => typeof part === 'string' && part !== '');
  return named.length > 0 ? named.join(' · ') : null;
}

/** The model and effort the session's latest message ran with (empty strings for the default). */
export function latestPick(commands: readonly RemoteCommand[]): { model: string; effort: string; agentMode: string } {
  const last = [...commands]
    .filter((command) => command.kind === 'send' || command.kind === 'start')
    .sort((a, b) => (parseInstant(b.created_at)?.getTime() ?? 0) - (parseInstant(a.created_at)?.getTime() ?? 0))[0];
  return { model: last?.model ?? '', effort: last?.effort ?? '', agentMode: last?.agent_mode ?? '' };
}

/** From this share of the context window the gauge warns and "Compact" is offered. */
export const CONTEXT_WARN = 80;

/** The context window used, in whole percent (at most 100); null when the hub did not say. */
export function contextPercent(context: { tokens?: unknown; window?: unknown } | null | undefined): number | null {
  const tokens = context?.tokens;
  const window = context?.window;
  if (typeof tokens !== 'number' || typeof window !== 'number' || !(window > 0) || tokens < 0) return null;
  return Math.min(100, Math.round((tokens / window) * 100));
}

/** The agents a new session may start with on that computer, Claude Code first. */
export function startAgents(machine: RemoteMachine | undefined, offered: boolean): MachineAgent[] {
  const agents = offered ? (machine?.agents ?? CLAUDE_ONLY) : CLAUDE_ONLY;
  return [...agents].sort((a, b) => Number(b.id === 'claude') - Number(a.id === 'claude'));
}

/** What the composer and the new-session dialog say of an agent's limits; null for Claude Code. */
export function agentNotes(agent: CodingAgent, supports: AgentSupports): string[] {
  if (agent === 'claude') return [];
  const copy = remoteCopy.agent;
  if (ACP_AGENT_NAMES.has(agent)) return [copy.acpLimits];
  return agent === 'codex' ? [copy.codexLimits, ...(supports.prompts ? [] : [copy.codexNoPrompts])] : [];
}

/** The repository picked first: the computer's default, else its first. */
export function defaultRepo(machine: RemoteMachine | undefined): string {
  return machine?.repos.find((repo) => repo.default)?.id ?? machine?.repos[0]?.id ?? '';
}

/** A branch the hub takes (`hub_sessions_remote.valid_branch`); empty is no branch. */
export function plainBranch(text: string): boolean {
  const branch = text.trim();
  if (branch === '') return true;
  if (!/^[A-Za-z0-9_][A-Za-z0-9._/-]{0,199}$/.test(branch) || branch.includes('..') || branch.includes('//') || branch.endsWith('/')) {
    return false;
  }
  return branch.split('/').every((part) => part !== '' && !part.startsWith('.') && !part.endsWith('.lock'));
}

/** The second confirmation of the user's own `!` command (shared node_modules/.venv), not Claude's ask. */
export function isShellPrompt(prompt: RemotePrompt): boolean {
  return prompt.kind === 'permission' && prompt.tool === 'Shell';
}

export function promptTitle(prompt: RemotePrompt, agent?: string | null): string {
  const copy = remoteCopy.prompt;
  const speaker = speakerName(agent);
  if (prompt.kind === 'question') return copy.question(speaker);
  if (prompt.kind === 'plan') return copy.plan(speaker);
  if (isShellPrompt(prompt)) return remoteCopy.shell.promptTitle;
  return prompt.tool ? copy.permission(speaker, prompt.tool) : copy.permissionAny(speaker);
}

/** What a question card holds: the options ticked and the user's own words. */
export interface QuestionPick {
  picked: string[];
  own: string;
}

/** The `answers` of an allow: one per question, keyed by its text; null while one is missing. */
export function answersOf(
  questions: readonly PromptQuestion[],
  picks: Readonly<Record<string, QuestionPick>>,
): Record<string, string | string[]> | null {
  const answers: Record<string, string | string[]> = {};
  for (const question of questions) {
    const pick = picks[question.question];
    const own = pick?.own.trim() ?? '';
    const picked = pick?.picked ?? [];
    if (own) answers[question.question] = own;
    else if (question.multi_select && picked.length > 0) answers[question.question] = [...picked];
    else if (!question.multi_select && picked.length === 1) answers[question.question] = picked[0]!;
    else return null;
  }
  return answers;
}

/** A tick on an option: a single choice replaces, a multiple one toggles. */
export function toggled(question: PromptQuestion, pick: QuestionPick | undefined, label: string): QuestionPick {
  const current = pick ?? { picked: [], own: '' };
  if (!question.multi_select) return { picked: [label], own: '' };
  const picked = current.picked.includes(label) ? current.picked.filter((l) => l !== label) : [...current.picked, label];
  return { ...current, picked };
}

/** Minutes left before a prompt expires, at least 0; null without a date. */
export function minutesLeft(prompt: RemotePrompt, now: Date): number | null {
  const at = parseInstant(prompt.expires_at);
  if (!at) return null;
  return Math.max(0, Math.ceil((at.getTime() - now.getTime()) / 60_000));
}

/** The latest active commands first, then the few last finished ones. */
export function shownCommands(commands: readonly RemoteCommand[], finished = 3): RemoteCommand[] {
  const active = commands.filter(isActive);
  // A failed message that holds its queue stays until Retry or Discard, however old.
  const paused = commands.filter((command) => command.paused === true && !isActive(command));
  const done = commands.filter((command) => !isActive(command) && command.paused !== true).slice(0, finished);
  return [...active, ...paused, ...done];
}
