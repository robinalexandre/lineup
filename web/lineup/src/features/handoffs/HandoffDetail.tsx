/**
 * One note (DESIGN §6.6): its chips, where it stands with the one thing to do about it, the
 * body as markdown with the computers' reports and the replies, the reply composer on a run
 * that waits for an answer, and "Modifier" on a plain note. A note that runs by itself is
 * read-only here: it changes on the computer.
 */

import { useRef, type ReactNode } from 'react';
import { Link } from 'react-router';
import type { Handoff } from '../../api/handoffs';
import { paths } from '../../app/links';
import { BottomBar, StatusGlyph } from '../../design/components';
import { Icon, type IconName } from '../../design/Icon';
import { Menu, type MenuItem } from '../../design/Menu';
import { assistantCopy } from '../assistant/copy';
import { handoffsCopy as copy } from './copy';
import { startCopy } from './startCopy';
import {
  bodySegments,
  canMessageAssistant,
  canSendToAssistant,
  canStartSession,
  caseOf,
  needsSigning,
  itemStatus,
  machineName,
  machineOf,
  noteMoment,
  noteWritten,
  promptOf,
  resumeCommand,
  runQuestion,
  runsByItself,
  type BodySegment,
} from './handoffsModel';
import { Markdown } from './Markdown';
import { ReplyComposer } from './ReplyComposer';
import { remoteOffered, useRemoteStatus } from '../sessions/remote/queries';
import { signCommand } from '../settings/trustCommands';
import { lists, offers } from '../../shared/assistant';
import { useNarrow } from '../../shared/hooks';
import { language } from '../../shared/i18n';

export interface HandoffDetailActions {
  done: () => void;
  cancel: () => void;
  restore: () => void;
  delete: () => void;
  edit: () => void;
  sendToAssistant: () => void;
  messageAssistant: () => void;
  copyCommand: (command: string) => void;
  startSession: () => void;
}

export function HandoffDetail({
  handoff,
  now,
  readOnly,
  sendingToAssistant,
  actions,
  replyRef,
}: {
  handoff: Handoff;
  now: Date;
  readOnly: boolean;
  sendingToAssistant: boolean;
  actions: HandoffDetailActions;
  replyRef?: React.RefObject<HTMLTextAreaElement | null>;
}) {
  const segments = bodySegments(handoff.body);
  const reports = segments.filter((s) => s.kind === 'report');
  const lastReport = reports[reports.length - 1];
  const reportRef = useRef<HTMLElement>(null);
  const kase = caseOf(handoff);
  const runs = runsByItself(handoff);
  const editable = !readOnly && handoff.state === 'open' && handoff.editable && !runs;
  const offersAssistant = !readOnly && canSendToAssistant(handoff) && !sendingToAssistant && offers('jobs');
  const offersAssistantMessage = canMessageAssistant(handoff) && offers('requests');
  const machines = useRemoteStatus().data?.machines;
  const open = kase === 'openPlain';
  const command = open ? resumeCommand(handoff, machines) : null;
  const offersSession = !readOnly && canStartSession(handoff) && lists('handoff_sessions') && remoteOffered();
  const unsigned = needsSigning(handoff);
  // Links are live only in a note a trusted computer signed (ARCHITECTURE §7).
  const links = handoff.signed;

  const narrow = useNarrow();
  // While an answer is pending, answering is the action: closing the note sits in the menu.
  const primary: { label: string; icon: IconName; onClick: () => void; key: string } | null =
    kase === 'closed'
      ? { label: copy.action.restore, icon: 'restore', onClick: actions.restore, key: 'E' }
      : kase === 'runPending'
        ? { label: copy.action.cancel, icon: 'close', onClick: actions.cancel, key: '' }
        : kase === 'awaitingAnswer'
          ? null
          : { label: copy.action.done, icon: 'check', onClick: actions.done, key: 'E' };

  const menu: (MenuItem | 'divider')[] = [];
  if (kase === 'awaitingAnswer') menu.push({ label: copy.action.done, icon: 'check', onSelect: actions.done, disabled: readOnly });
  if (kase === 'openPlain' || kase === 'awaitingAnswer') {
    menu.push({ label: copy.action.cancel, icon: 'close', onSelect: actions.cancel, disabled: readOnly });
  }
  if (offersSession) menu.push({ label: startCopy.action, icon: 'play', onSelect: actions.startSession });
  if (command) menu.push({ label: copy.action.copyCommand, icon: 'terminal', onSelect: () => actions.copyCommand(command) });
  if (open) menu.push({ label: startCopy.copyPrompt, icon: 'copy', onSelect: () => actions.copyCommand(promptOf(handoff)) });
  if (offersAssistant) menu.push({ label: copy.action.sendToAssistant, icon: 'paperplane', onSelect: actions.sendToAssistant });
  if (offersAssistantMessage) menu.push({ label: assistantCopy.action, icon: 'paperplane', onSelect: actions.messageAssistant });
  if (menu.length > 0) menu.push('divider');
  menu.push({ label: copy.action.delete, icon: 'trash', onSelect: actions.delete, destructive: true, disabled: readOnly });

  const buttons = (
    <>
      {primary ? (
        <button
          type="button"
          className="button"
          onClick={primary.onClick}
          disabled={readOnly}
          title={primary.key ? `${primary.label} (${primary.key})` : primary.label}
        >
          <Icon name={primary.icon} size={14} />
          {primary.label}
        </button>
      ) : null}
      {editable ? (
        <button type="button" className="button" onClick={actions.edit}>
          <Icon name="pencil" size={14} />
          {copy.action.edit}
        </button>
      ) : null}
      <Menu label={copy.action.more} items={menu} />
    </>
  );

  return (
    <article className="handoff-detail" aria-labelledby="handoff-title">
      {narrow && primary ? (
        <BottomBar label={copy.detail.actions}>{buttons}</BottomBar>
      ) : (
        <div className="handoff-detail__toolbar">{buttons}</div>
      )}

      <header className="handoff-detail__header">
        <h2 className="handoff-detail__title" id="handoff-title" lang={guessLang(handoff.title)}>
          {handoff.title}
        </h2>
        <Chips handoff={handoff} now={now} />
      </header>

      <StateCard
        handoff={handoff}
        now={now}
        sendingToAssistant={sendingToAssistant}
        hasReport={lastReport !== undefined}
        command={command}
        prompt={open && !command ? promptOf(handoff) : null}
        onStartSession={offersSession ? actions.startSession : null}
        approval={unsigned ? signCommand(handoff.id) : null}
        question={kase === 'awaitingAnswer' ? runQuestion(handoff.body) : null}
        reply={
          kase === 'awaitingAnswer' ? <ReplyComposer handoff={handoff} readOnly={readOnly} inputRef={replyRef} asNote={unsigned} /> : null
        }
        onReadReport={() => reportRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' })}
        onCopyCommand={actions.copyCommand}
        onRestore={readOnly ? null : actions.restore}
        onSendToAssistant={offersAssistant ? actions.sendToAssistant : null}
        onMessageAssistant={offersAssistantMessage ? actions.messageAssistant : null}
      />

      {runs && handoff.state === 'open' ? (
        <p className="handoff-detail__note t-subheadline">
          <Icon name="info" size={13} />
          {copy.detail.runsAloneNote}
        </p>
      ) : null}

      <div className="handoff-body">
        {segments.map((segment, index) => (
          <Segment
            key={index}
            segment={segment}
            handoff={handoff}
            now={now}
            links={links}
            isLastReport={segment === lastReport}
            reportRef={segment === lastReport ? reportRef : undefined}
          />
        ))}
      </div>
    </article>
  );
}

/** A title in the other language than the app's: a screen reader reads it in its own language. */
function guessLang(text: string): string | undefined {
  const lowered = ` ${text.toLowerCase()} `;
  const guess = /[éèàçê]| (le|la|les|des|du|de|un|une) /.test(lowered)
    ? 'fr'
    : / (the|and|to|of|with|fix|write|continue|add|update) /.test(lowered)
      ? 'en'
      : undefined;
  return guess === language() ? undefined : guess;
}

function Chip({ icon, children, label, mono = false, tone }: { icon: IconName; children: ReactNode; label?: string; mono?: boolean; tone?: 'handoff' }) {
  return (
    <span className={`chip handoff-chip${tone ? ' handoff-chip--domain' : ''}`} aria-label={label}>
      <Icon name={icon} size={12} />
      <span className={mono ? 't-mono' : undefined}>{children}</span>
    </span>
  );
}

/** De, Écrit le, Dépôt, Branche, where it runs and its scope, Signé. */
function Chips({ handoff, now }: { handoff: Handoff; now: Date }) {
  const written = noteWritten(handoff.date, now);
  const runs = runsByItself(handoff);
  const scope = handoff.scope && handoff.scope in copy.scope ? copy.scope[handoff.scope as keyof typeof copy.scope] : null;
  return (
    <div className="handoff-chips">
      {handoff.from ? <Chip icon="laptop">{copy.chip.from(machineName(handoff.from))}</Chip> : null}
      {written ? <Chip icon="calendar">{copy.chip.written(written)}</Chip> : null}
      {handoff.repo ? (
        <Chip icon="folder" mono tone="handoff" label={copy.chip.repo(handoff.repo)}>
          {handoff.repo}
        </Chip>
      ) : null}
      {handoff.branch ? (
        <Chip icon="branch" mono tone="handoff" label={copy.chip.branch(handoff.branch)}>
          {handoff.branch}
        </Chip>
      ) : null}
      {runs ? <Chip icon="settings">{copy.chip.runsOn(machineName(machineOf(handoff)))}</Chip> : null}
      {runs && scope ? <Chip icon="lock">{scope}</Chip> : null}
      {!runs && handoff.for ? <Chip icon="chevronRight">{copy.chip.for(machineName(handoff.for))}</Chip> : null}
      {handoff.signed ? <Chip icon="seal">{copy.chip.signed}</Chip> : null}
    </div>
  );
}

function headline(handoff: Handoff, now: Date): string {
  if (handoff.state === 'done') return copy.state.closedDone;
  if (handoff.state === 'canceled') return copy.state.canceled;
  const machine = machineName(machineOf(handoff));
  if (needsSigning(handoff)) return copy.state.approveFirst(machine);
  if (!runsByItself(handoff)) {
    return handoff.waits_for_you && handoff.from ? copy.state.fromElsewhere(machineName(handoff.from)) : copy.state.open;
  }
  switch (handoff.status) {
    case 'running':
      return copy.state.running(machine);
    case 'needs-you':
      return copy.state.needsYou(machine);
    case 'failed':
      return copy.state.failed(machine);
    case 'done':
      return copy.state.done(machine);
    default: {
      const when = handoff.run && handoff.run !== 'now' ? noteMoment(handoff.run, now) : null;
      return when ? copy.state.scheduled(machine, when) : copy.state.queued(machine);
    }
  }
}

function detailLine(handoff: Handoff, now: Date, showsCommand: boolean): string | null {
  if (handoff.state === 'done' || handoff.state === 'canceled') {
    const when = noteMoment(handoff.closed, now);
    return when ? copy.state.closedAt(when) : null;
  }
  if (needsSigning(handoff)) return copy.state.approveWhy;
  if (!runsByItself(handoff)) {
    if (!showsCommand) return null;
    return handoff.waits_for_you ? copy.state.fromElsewhereDetail : copy.state.openDetail;
  }
  switch (handoff.status) {
    case 'running': {
      const when = noteMoment(handoff.started, now);
      return when ? copy.state.since(when) : null;
    }
    case 'needs-you':
      return handoff.signed ? copy.state.needsYouDetail : null;
    case 'failed':
      return handoff.signed ? copy.state.failedDetail : null;
    case 'done': {
      const when = noteMoment(handoff.ended, now);
      return when ? copy.state.ended(when) : null;
    }
    default:
      return copy.state.queuedDetail;
  }
}

function CommandBlock({ command, label, onCopy }: { command: string; label: string; onCopy: (command: string) => void }) {
  return (
    <div className="command-block">
      <span className="t-mono command-block__text">{command}</span>
      <button type="button" className="button button--icon" aria-label={label} title={label} onClick={() => onCopy(command)}>
        <Icon name="copy" size={15} />
      </button>
    </div>
  );
}

/** Where the note stands, in one sentence, with the one thing to do about it. */
function StateCard({
  handoff,
  now,
  sendingToAssistant,
  hasReport,
  command,
  prompt,
  onStartSession,
  approval,
  question,
  reply,
  onReadReport,
  onCopyCommand,
  onRestore,
  onSendToAssistant,
  onMessageAssistant,
}: {
  question: string | null;
  reply: ReactNode;
  handoff: Handoff;
  now: Date;
  sendingToAssistant: boolean;
  hasReport: boolean;
  command: string | null;
  /** The note as a message, where no computer has an agent that picks it up by its id. */
  prompt: string | null;
  onStartSession: (() => void) | null;
  /** The command that approves an unsigned note, on the computer that runs it. */
  approval: string | null;
  onReadReport: () => void;
  onCopyCommand: (command: string) => void;
  onRestore: (() => void) | null;
  onSendToAssistant: (() => void) | null;
  onMessageAssistant: (() => void) | null;
}) {
  const status = itemStatus(handoff);
  const kase = caseOf(handoff);
  const detail = detailLine(handoff, now, command !== null);
  const machine = machineName(machineOf(handoff));
  const title = headline(handoff, now);
  return (
    <section className={`state-card${status === 'attention' ? ' state-card--attention' : ''}`} aria-label={title}>
      <div className="state-card__line">
        <StatusGlyph status={status} />
        <div className="state-card__text">
          <p className={`state-card__headline${status === 'attention' ? ' tone-text--pending' : ''}`}>{title}</p>
          {detail ? <p className="t-subheadline">{detail}</p> : null}
          {handoff.assistant_job ? (
            <p className="state-card__assistant t-subheadline">
              <Icon name="paperplane" size={12} />
              {copy.state.sentToAssistant(handoff.assistant_job)}
            </p>
          ) : sendingToAssistant ? (
            <p className="state-card__assistant t-subheadline" role="status">
              <Icon name="refresh" size={12} className="is-spinning-icon" />
              {copy.state.sendingToAssistant}
            </p>
          ) : null}
        </div>
      </div>
      {command ? <CommandBlock command={command} label={copy.action.copyCommand} onCopy={onCopyCommand} /> : null}
      {prompt ? (
        <button type="button" className="button capsule-button" title={startCopy.promptDetail} onClick={() => onCopyCommand(prompt)}>
          <Icon name="copy" size={14} />
          {startCopy.copyPrompt}
        </button>
      ) : null}
      {onStartSession ? (
        <button type="button" className="button capsule-button" onClick={onStartSession}>
          <Icon name="play" size={14} />
          {startCopy.action}
        </button>
      ) : null}
      {handoff.coding_session ? (
        <Link className="button capsule-button" to={paths.session(handoff.coding_session)}>
          <Icon name="terminal" size={14} />
          {startCopy.open}
        </Link>
      ) : null}
      {approval ? (
        <>
          <ol className="state-card__steps">
            {copy.state.approveSteps(machine).map((step) => (
              <li key={step}>{step}</li>
            ))}
            <li className="state-card__command">
              <div className="command-block">
                <span className="t-mono command-block__text">{approval}</span>
              </div>
            </li>
            {kase === 'awaitingAnswer' ? <li>{copy.state.approveThen}</li> : null}
          </ol>
          <button type="button" className="button button--primary" onClick={() => onCopyCommand(approval)}>
            <Icon name="copy" size={14} />
            {copy.action.copyApproval}
          </button>
        </>
      ) : null}
      {question ? <p className="state-card__question">{question}</p> : null}
      {approval && reply ? (
        <details className="state-card__note">
          <summary>{copy.reply.addAnyway}</summary>
          {reply}
        </details>
      ) : (
        reply
      )}
      {kase === 'openPlain' && onSendToAssistant ? (
        <button type="button" className="button capsule-button" onClick={onSendToAssistant}>
          <Icon name="paperplane" size={14} />
          {copy.action.sendToAssistant}
        </button>
      ) : null}
      {kase === 'openPlain' && onMessageAssistant ? (
        <button type="button" className="button capsule-button" onClick={onMessageAssistant}>
          <Icon name="paperplane" size={14} />
          {assistantCopy.action}
        </button>
      ) : null}
      {(kase === 'runDone' || kase === 'awaitingAnswer') && hasReport ? (
        <button type="button" className={approval ? "button button--plain" : "button capsule-button"} onClick={onReadReport}>
          <Icon name="report" size={14} />
          {copy.action.readReport}
        </button>
      ) : null}
      {kase === 'closed' && onRestore ? (
        <button type="button" className="button capsule-button" onClick={onRestore}>
          <Icon name="restore" size={14} />
          {copy.action.restore}
        </button>
      ) : null}
    </section>
  );
}

function Segment({
  segment,
  handoff,
  now,
  links,
  isLastReport,
  reportRef,
}: {
  segment: BodySegment;
  handoff: Handoff;
  now: Date;
  links: boolean;
  isLastReport: boolean;
  reportRef?: React.RefObject<HTMLElement | null>;
}) {
  if (segment.kind === 'note') return <Markdown source={segment.text} links={links} />;
  if (segment.kind === 'report') {
    const tone =
      isLastReport && (handoff.status === 'failed' || handoff.status === 'needs-you')
        ? 'attention'
        : isLastReport && handoff.status === 'done'
          ? 'ok'
          : 'quiet';
    return (
      <section ref={reportRef} className={`segment-card segment-card--report segment-card--${tone}`} aria-label={copy.detail.report(machineName(segment.machine))}>
        <header className="segment-card__header">
          <Icon name="report" size={15} />
          <span className="segment-card__title">{copy.detail.report(machineName(segment.machine))}</span>
          {segment.stamp ? <span className="t-caption t-secondary">{noteMoment(segment.stamp, now) ?? segment.stamp}</span> : null}
        </header>
        {/* A computer's report quotes what it read: never a live link. */}
        {segment.text ? <Markdown source={segment.text} links={false} /> : <p className="t-secondary">{copy.detail.reportEmpty}</p>}
      </section>
    );
  }
  return (
    <section className="segment-card segment-card--reply" aria-label={copy.detail.reply}>
      <header className="segment-card__header">
        <Icon name="reply" size={15} />
        <span className="segment-card__title">{copy.detail.reply}</span>
        {segment.stamp ? <span className="t-caption t-secondary">{noteMoment(segment.stamp, now) ?? segment.stamp}</span> : null}
      </header>
      <Markdown source={segment.text} links={links} />
    </section>
  );
}
