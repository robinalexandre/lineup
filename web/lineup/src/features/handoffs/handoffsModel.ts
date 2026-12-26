/**
 * What Handoffs shows, as pure functions of the notes (the native `HandoffPresentation`,
 * `HandoffActions` and `NoteDates`): the sections, the case that decides the actions, the
 * status words, the dates, and the body cut into the author's text, the computers' reports
 * and the replies.
 */

import type { Handoff } from '../../api/handoffs';
import type { RemoteMachine } from '../../api/sessionsRemote';
import { itemStatusOf, type ItemStatus } from '../../design/components';
import { handoffRunWorkStatus } from '../../shared/workStatus';
import { shortDate, timeOfDay } from '../../shared/format';
import { locale } from '../../shared/i18n';
import { handoffsCopy as copy } from './copy';

// --- Dates ---------------------------------------------------------------------------------

interface LocalMoment {
  date: Date;
  hasTime: boolean;
  hour: number;
  minute: number;
}

function parse(text: string | null | undefined): LocalMoment | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}))?$/.exec((text ?? '').trim());
  if (!match) return null;
  const [, y, mo, d, h, mi] = match;
  const hour = Number(h ?? 0);
  const minute = Number(mi ?? 0);
  return { date: new Date(Number(y), Number(mo) - 1, Number(d), hour, minute), hasTime: h !== undefined, hour, minute };
}

function dayOffset(from: Date, to: Date): number {
  const a = new Date(from.getFullYear(), from.getMonth(), from.getDate(), 12).getTime();
  const b = new Date(to.getFullYear(), to.getMonth(), to.getDate(), 12).getTime();
  return Math.round((b - a) / 86_400_000);
}

/** "aujourd’hui", "demain", "hier", else "jeu. 27 nov.". */
export function noteDay(date: Date, now: Date): string {
  switch (dayOffset(now, date)) {
    case 0:
      return copy.dates.today;
    case 1:
      return copy.dates.tomorrow;
    case -1:
      return copy.dates.yesterday;
    default:
      return new Intl.DateTimeFormat(locale(), {
        weekday: 'short',
        day: 'numeric',
        month: 'short',
        ...(date.getFullYear() === now.getFullYear() ? {} : { year: 'numeric' }),
      }).format(date);
  }
}

/** `2026-11-27 08:00` → "demain 8 h 00"; a bare day → "demain". */
export function noteMoment(text: string | null | undefined, now: Date): string | null {
  const moment = parse(text);
  if (!moment) return null;
  const day = noteDay(moment.date, now);
  return moment.hasTime ? copy.dates.dayTime(day, timeOfDay(moment.hour, moment.minute)) : day;
}

/** "26 nov. à 13 h 10", for the chips of a detail. */
export function noteWritten(text: string | null | undefined, now: Date): string | null {
  const moment = parse(text);
  if (!moment) return null;
  const day = shortDate(moment.date, now);
  return moment.hasTime ? copy.dates.dateAt(day, timeOfDay(moment.hour, moment.minute)) : day;
}

export function noteDate(text: string | null | undefined): Date | null {
  return parse(text)?.date ?? null;
}

/** "mac", "windows", and "l’iPhone" for a note written from the app. */
export function machineName(name: string | null | undefined): string {
  if (!name) return '?';
  return name.toLowerCase() === 'iphone' ? copy.iphone : name;
}

// --- Cases and sections --------------------------------------------------------------------

export type HandoffSection = 'forYou' | 'open' | 'closed';
export type HandoffCase = 'openPlain' | 'awaitingAnswer' | 'runDone' | 'runPending' | 'closed';

/** A run note is one with any `run`; `run: none` reads `null` but `editable: false` tells it. */
export function runsByItself(handoff: Handoff): boolean {
  return handoff.run !== null || (!handoff.editable && handoff.status !== null);
}

export function sectionOf(handoff: Handoff): HandoffSection {
  if (handoff.state !== 'open') return 'closed';
  // A finished run is news to read, not something that waits (the overview files it the same way).
  if (runsByItself(handoff) && handoff.status === 'done') return 'open';
  return handoff.waits_for_you ? 'forYou' : 'open';
}

/** What a stopped run asks: the last question of its report, else the report itself, as plain text. */
export function runQuestion(body: string): string | null {
  const report = bodySegments(body)
    .filter((segment) => segment.kind === 'report')
    .pop();
  const lines = (report?.text ?? '')
    .split('\n')
    .map((line) => line.replace(/^\s*(?:#{1,6}|[-*>]|\d+\.)\s+/, '').replace(/\*\*|`/g, '').trim())
    .filter(Boolean);
  const questions = lines.join(' ').match(/[^.!?。！？]*(?:[.](?=\S)[^.!?。！？]*)*[?？]/g);
  return questions?.pop()?.trim() || lines.join('\n') || null;
}

export function caseOf(handoff: Handoff): HandoffCase {
  if (handoff.state !== 'open') return 'closed';
  if (!runsByItself(handoff)) return 'openPlain';
  if (handoff.status === 'needs-you' || handoff.status === 'failed') return 'awaitingAnswer';
  if (handoff.status === 'done') return 'runDone';
  return 'runPending';
}

/** The computer a self-running note runs on, or the one a plain note is meant for. */
export function machineOf(handoff: Handoff): string | null {
  return handoff.run_by ?? handoff.for;
}

export function repoName(handoff: Handoff): string | null {
  return handoff.repo?.split('/').filter(Boolean).pop() ?? null;
}

/** An unsigned run note does not run by itself until a trusted computer signs it. One that runs
 * now or has finished asks for nothing. */
export function needsSigning(handoff: Handoff): boolean {
  const over = handoff.status === 'running' || handoff.status === 'done';
  return runsByItself(handoff) && handoff.state === 'open' && !handoff.signed && !over;
}

/** A run is under way or about to start: cancelling or deleting does not stop it. */
export function runMayStart(handoff: Handoff): boolean {
  return (
    runsByItself(handoff) &&
    handoff.state === 'open' &&
    (handoff.status === null || handoff.status === 'queued' || handoff.status === 'running')
  );
}

/** A run note that came back waiting for an answer or failed: the reply composer shows. */
export function takesReply(handoff: Handoff): boolean {
  return handoff.state === 'open' && runsByItself(handoff) && (handoff.status === 'needs-you' || handoff.status === 'failed');
}

/** An open plain note with an `owner/name` repo, that no job or coding session has (the server checks again). */
export function canSendToAssistant(handoff: Handoff): boolean {
  return (
    handoff.state === 'open' &&
    !runsByItself(handoff) &&
    handoff.assistant_job === null &&
    !handoff.coding_session &&
    (handoff.repo ?? '').includes('/')
  );
}

/** An open plain note with no `owner/name` repo: no job, but a request in the assistant's chat. */
export function canMessageAssistant(handoff: Handoff): boolean {
  return handoff.state === 'open' && !runsByItself(handoff) && !(handoff.repo ?? '').includes('/');
}

export function itemStatus(handoff: Handoff): ItemStatus {
  if (handoff.state === 'done') return 'ready';
  if (handoff.state !== 'open') return 'quiet';
  if (runsByItself(handoff)) {
    const work = handoffRunWorkStatus(handoff.status);
    return work === 'idle' ? 'waiting' : itemStatusOf(work);
  }
  return handoff.waits_for_you ? 'attention' : 'quiet';
}

/** The status word of the row, in its colour: "en cours", "attend ta réponse"… */
export function statusWord(handoff: Handoff, now: Date): { text: string; status: ItemStatus } | null {
  if (handoff.state === 'done') return { text: copy.status.closedDone, status: 'ready' };
  if (handoff.state === 'canceled') return { text: copy.status.canceled, status: 'quiet' };
  if (!runsByItself(handoff)) return handoff.waits_for_you ? { text: copy.status.pickUp, status: 'attention' } : null;
  switch (handoff.status) {
    case 'running':
      return { text: copy.status.running, status: 'running' };
    case 'done':
      return { text: copy.status.done, status: 'ready' };
    case 'needs-you':
      return { text: copy.status.needsYou, status: 'attention' };
    case 'failed':
      return { text: copy.status.failed, status: 'failed' };
    default: {
      const when = handoff.run && handoff.run !== 'now' ? noteMoment(handoff.run, now) : null;
      return when ? { text: copy.status.scheduled(when), status: 'waiting' } : { text: copy.status.queued, status: 'waiting' };
    }
  }
}

export interface ContextPiece {
  text: string;
  mono?: boolean;
  status?: ItemStatus;
}

/** "en cours · de mac · widgets · s’exécute seul sur windows" (status first, DESIGN §6.6). */
export function contextParts(handoff: Handoff, now: Date, showsRepo = true): ContextPiece[] {
  const parts: ContextPiece[] = [];
  const word = statusWord(handoff, now);
  if (word) parts.push(word);
  if (handoff.from) parts.push({ text: copy.row.from(machineName(handoff.from)) });
  const repo = repoName(handoff);
  if (showsRepo && repo) parts.push({ text: repo, mono: true });
  const machine = machineOf(handoff);
  if (needsSigning(handoff)) parts.push({ text: copy.row.toSign(machineName(machine ?? '')), status: 'attention' });
  else if (runsByItself(handoff)) parts.push({ text: machine ? copy.row.runsOn(machineName(machine)) : copy.row.runsAlone });
  else if (handoff.for) parts.push({ text: copy.row.for(machineName(handoff.for)) });
  return parts;
}

export interface HandoffGroup {
  name: string | null;
  handoffs: Handoff[];
}

/** Its latest event, as Aujourd'hui dates it. */
export const latestStamp = (h: Handoff) => h.closed ?? h.ended ?? h.started ?? h.date;

/** A section's notes grouped by the tail of their repo, newest first, "Général" last. */
export function groupedIn(handoffs: Handoff[], section: HandoffSection): HandoffGroup[] {
  const notes = handoffs
    .filter((h) => sectionOf(h) === section)
    .sort((a, b) => {
      const left = latestStamp(a) ?? '';
      const right = latestStamp(b) ?? '';
      return left < right ? 1 : left > right ? -1 : 0;
    });
  const groups = new Map<string | null, Handoff[]>();
  for (const note of notes) {
    const name = repoName(note);
    groups.set(name, [...(groups.get(name) ?? []), note]);
  }
  const named = [...groups.entries()].filter(([name]) => name !== null).map(([name, list]) => ({ name, handoffs: list }));
  const general = groups.get(null);
  return general ? [...named, { name: null, handoffs: general }] : named;
}

/**
 * What to type on a computer to pick the note up: Claude Code finds it by its id, with the handoff
 * skill. No other agent can, so none is offered where no computer has Claude Code (one without a
 * runner does not say; none saying: not known); the note is then copied as a prompt (`promptOf`).
 */
export function resumeCommand(handoff: Handoff, machines: readonly RemoteMachine[] = []): string | null {
  const paired = machines.filter((machine) => machine.runner);
  const there = paired.filter((machine) => machine.machine === handoff.for);
  const seen = there.length > 0 ? there : paired;
  if (seen.length > 0 && !seen.some((machine) => machine.agents.some((agent) => agent.id === 'claude'))) return null;
  return `claude "pick up the handoff ${handoff.id}"`;
}

/** The note as a message for any coding agent. */
export function promptOf(handoff: Handoff): string {
  const body = handoff.body.trim();
  return body.startsWith('# ') ? body : `# ${handoff.title}\n\n${body}`;
}

/** An open plain note a session can start from: not one that runs by itself or was handed over. */
export function canStartSession(handoff: Handoff): boolean {
  return caseOf(handoff) === 'openPlain' && !handoff.assistant_job && !handoff.coding_session;
}

// --- The body ------------------------------------------------------------------------------

export type BodySegment =
  | { kind: 'note'; text: string }
  | { kind: 'report'; machine: string; stamp: string | null; text: string }
  | { kind: 'reply'; stamp: string | null; author: string | null; text: string };

const MOMENT = /^\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?$/;

function splitStamp(title: string): [string, string | null] {
  const match = /^(.*?)\s*\(([^()]*)\)$/.exec(title);
  if (!match) return [title.trim(), null];
  return [match[1]!.trim(), MOMENT.test(match[2]!.trim()) ? match[2]!.trim() : null];
}

type Heading = { kind: 'replies' } | { kind: 'report'; machine: string; stamp: string | null } | { kind: 'reply'; stamp: string | null };

/** `## Run on windows, 2026-11-26 15:05 · done`, `## Run on windows (…)`, `## Replies`, `## Reply (…)`. */
function headingKind(trimmed: string): Heading | null {
  if (!trimmed.startsWith('## ')) return null;
  const title = trimmed.slice(3).trim();
  if (title === 'Replies') return { kind: 'replies' };
  if (title.startsWith('Run on ')) {
    const rest = title.slice('Run on '.length);
    const comma = rest.indexOf(',');
    if (comma >= 0) {
      const machine = rest.slice(0, comma).trim();
      const stamp = rest.slice(comma + 1).split(' · ')[0]!.trim();
      return machine && MOMENT.test(stamp) ? { kind: 'report', machine, stamp } : null;
    }
    const [machine, stamp] = splitStamp(rest);
    return machine && stamp ? { kind: 'report', machine, stamp } : null;
  }
  const [head, stamp] = splitStamp(title);
  return head === 'Reply' && stamp ? { kind: 'reply', stamp } : null;
}

/** `- 2026-11-26 16:00 · iphone: Only the new ones.` */
function replyLine(line: string): { stamp: string; author: string; text: string } | null {
  const match = /^(\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?) · ([^:]+): (.*)$/.exec(line);
  return match ? { stamp: match[1]!, author: match[2]!.trim(), text: match[3]! } : null;
}

/**
 * Cuts the note where a computer reported or someone replied, and at each heading of the
 * author's own text. A heading inside a code fence is text.
 */
export function bodySegments(body: string): BodySegment[] {
  const segments: BodySegment[] = [];
  let kind: Heading | { kind: 'note' } = { kind: 'note' };
  let lines: string[] = [];
  let fence: string | null = null;

  const close = () => {
    const text = lines.join('\n').trim();
    switch (kind.kind) {
      case 'note':
        if (text) segments.push({ kind: 'note', text });
        break;
      case 'report':
        segments.push({ kind: 'report', machine: kind.machine, stamp: kind.stamp, text });
        break;
      case 'reply':
        if (text) segments.push({ kind: 'reply', stamp: kind.stamp, author: null, text });
        break;
      case 'replies': {
        const found: { stamp: string | null; author: string | null; text: string }[] = [];
        for (const line of lines) {
          const trimmed = line.trim();
          const reply = trimmed.startsWith('- ') ? replyLine(trimmed.slice(2)) : null;
          if (reply) found.push(reply);
          else if (trimmed) {
            if (found.length === 0) found.push({ stamp: null, author: null, text: trimmed });
            else found[found.length - 1]!.text += `\n${trimmed}`;
          }
        }
        for (const reply of found) segments.push({ kind: 'reply', ...reply });
        break;
      }
    }
  };

  for (const line of body.split('\n')) {
    const trimmed = line.trim();
    if (fence) {
      if (trimmed.startsWith(fence)) fence = null;
    } else if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      fence = trimmed.slice(0, 3);
    } else {
      const heading = headingKind(trimmed);
      if (heading) {
        close();
        kind = heading;
        lines = [];
        continue;
      }
      if (kind.kind === 'note' && /^#{1,6} /.test(trimmed)) {
        close();
        lines = [];
      }
    }
    lines.push(line);
  }
  close();
  return segments;
}

/** A reply as the note will hold it: its lines joined by spaces. */
export function oneLine(text: string): string {
  return text
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean)
    .join(' ');
}

/** The note's first lines without their headings, for a peek. */
export function peekText(handoff: Handoff): string | null {
  for (const segment of bodySegments(handoff.body)) {
    if (segment.kind !== 'note') continue;
    const line = oneLine(
      segment.text
        .split('\n')
        .filter((l) => !l.trim().startsWith('#'))
        .join('\n'),
    );
    if (line) return line;
  }
  return null;
}

/** The hub's reasons a note cannot go to the assistant, which no retry changes. */
export function assistantFailure(code: string): string | null {
  switch (code) {
    case 'needs_repo':
      return copy.assistant.needsRepo;
    case 'jobs_off':
      return copy.assistant.jobsOff;
    case 'too_long':
      return copy.assistant.tooLong;
    default:
      return null;
  }
}

/** `owner/name`, both parts made of letters, digits, `.`, `-` and `_`; empty means "Aucun". */
export function repoIsValid(value: string): boolean {
  const repo = value.trim();
  if (!repo) return true;
  return /^[\p{L}\p{N}._-]+\/[\p{L}\p{N}._-]+$/u.test(repo);
}
