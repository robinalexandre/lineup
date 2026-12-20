/**
 * The elements of a transcript (DESIGN §6.7): prompts in blocks ("Toi · 14:02"), replies as
 * plain reading text with markdown, one folded line per turn of tools, labelled answers,
 * markers, and the sub-agents a turn launched. Long messages fold to a few screens' worth.
 */

import type { ReactNode } from 'react';
import type { Message, MessageAgent, SessionAgent, ToolCall } from '../../api/sessions';
import { StatusGlyph } from '../../design/components';
import { commonCopy } from '../../shared/copy';
import { clock, parseInstant } from '../../shared/format';
import { sessionsCopy } from './copy';
import { Glyph } from './Glyph';
import { Markdown, MarkedText } from './Markdown';
import { rewindCopy } from './rewind/copy';
import { agentWorkStatus, formatDuration, shortToolName, toolSummary } from './model';

/** A message longer than this folds until "Afficher la suite". */
export const FOLD_CHARS = 2400;
export const FOLD_LINES = 40;

export function isLong(text: string | null): boolean {
  if (!text) return false;
  if (text.length > FOLD_CHARS) return true;
  let lines = 1;
  for (let i = 0; i < text.length; i += 1) {
    if (text.charCodeAt(i) === 10 && (lines += 1) > FOLD_LINES) return true;
  }
  return false;
}

function Foldable({
  long,
  unfolded,
  onToggle,
  children,
}: {
  long: boolean;
  unfolded: boolean;
  onToggle: () => void;
  children: ReactNode;
}) {
  if (!long) return <>{children}</>;
  return (
    <>
      <div className={`foldable${unfolded ? '' : ' is-folded'}`}>{children}</div>
      <button type="button" className="button button--plain foldable__toggle" aria-expanded={unfolded} onClick={onToggle}>
        <Glyph name="chevronUp" size={12} className={unfolded ? undefined : 'is-flipped'} />
        {unfolded ? sessionsCopy.transcript.showLess : sessionsCopy.transcript.showMore}
      </button>
    </>
  );
}

export interface BlockContext {
  inAgent: boolean;
  needle?: string;
  onCopy: (text: string) => void;
  /** "Rewind to here" and "Fork from here" on the user's messages (§8.25); absent where not offered. */
  rewind?: {
    enabled: boolean;
    why: string | null;
    onRewind: (message: Message) => void;
    onFork: (message: Message) => void;
  };
}

/** What the user typed: a block on the grouped background; commands and shell input as capsules. */
export function PromptBlock({
  message,
  context,
  unfolded,
  onToggleFold,
}: {
  message: Message;
  context: BlockContext;
  unfolded: boolean;
  onToggleFold: () => void;
}) {
  const at = parseInstant(message.ts);
  const who =
    message.origin === 'system'
      ? sessionsCopy.transcript.originSystem
      : message.origin === 'sdk'
        ? sessionsCopy.transcript.originSdk
        : context.inAgent
          ? sessionsCopy.transcript.brief
          : sessionsCopy.transcript.you;
  const text = message.text ?? '';
  const capsule = message.kind === 'command' || message.kind === 'shell';
  return (
    <div className="prompt-block">
      <p className="prompt-block__label">
        <Glyph name={context.inAgent ? 'brief' : 'person'} size={12} />
        {at ? `${who} · ${clock(at)}` : who}
      </p>
      {capsule ? (
        <p className="prompt-block__command t-mono" data-hub-content>
          {message.kind === 'shell' ? <Glyph name="terminal" size={13} /> : null}
          <MarkedText text={text} needle={context.needle} />
        </p>
      ) : text ? (
        <Foldable long={isLong(text)} unfolded={unfolded} onToggle={onToggleFold}>
          <p className="prompt-block__text" data-hub-content>
            <MarkedText text={text} needle={context.needle} />
          </p>
        </Foldable>
      ) : null}
      {message.images > 0 ? (
        <p className="prompt-block__images">
          <Glyph name="image" size={13} />
          {sessionsCopy.transcript.images(message.images)}
        </p>
      ) : null}
      {context.rewind && message.kind === 'prompt' && message.role === 'user' && message.origin !== 'system' && message.uuid ? (
        <div className="prompt-block__actions" role="group" aria-label={rewindCopy.actions} title={context.rewind.why ?? undefined}>
          <button
            type="button"
            className="button button--plain"
            disabled={!context.rewind.enabled}
            aria-label={rewindCopy.rewindLabel}
            onClick={() => context.rewind?.onRewind(message)}
          >
            {rewindCopy.rewind}
          </button>
          <button
            type="button"
            className="button button--plain"
            disabled={!context.rewind.enabled}
            aria-label={rewindCopy.forkLabel}
            onClick={() => context.rewind?.onFork(message)}
          >
            {rewindCopy.fork}
          </button>
        </div>
      ) : null}
    </div>
  );
}

export function ReplyBlock({
  text,
  context,
  unfolded,
  onToggleFold,
}: {
  text: string;
  context: BlockContext;
  unfolded: boolean;
  onToggleFold: () => void;
}) {
  return (
    <Foldable long={isLong(text)} unfolded={unfolded} onToggle={onToggleFold}>
      <Markdown text={text} needle={context.needle} onCopy={context.onCopy} />
    </Foldable>
  );
}

function ToolRow({ tool, needle }: { tool: ToolCall; needle?: string }) {
  const status =
    tool.ok === true
      ? sessionsCopy.transcript.toolOk
      : tool.ok === false
        ? sessionsCopy.transcript.toolError
        : sessionsCopy.transcript.toolNoResult;
  return (
    <li className="tool-row">
      <span className={`tool-row__mark tool-row__mark--${tool.ok === true ? 'ok' : tool.ok === false ? 'failed' : 'none'}`}>
        <Glyph name={tool.ok === true ? 'succeeded' : tool.ok === false ? 'failed' : 'unknown'} size={13} label={status} />
      </span>
      <span className="tool-row__name t-mono" title={tool.name ?? undefined}>
        {shortToolName(tool.name)}
      </span>
      {tool.label ? (
        <span className="tool-row__label" data-hub-content>
          <MarkedText text={tool.label} needle={needle} />
        </span>
      ) : null}
    </li>
  );
}

/** "14 outils · Bash 6 · Edit 4 · Read 4", unfolding to each call with its ok / erreur mark. */
export function ToolsLine({
  message,
  unfolded,
  onToggle,
  showsRetentionNote,
  needle,
}: {
  message: Message;
  unfolded: boolean;
  onToggle: () => void;
  showsRetentionNote: boolean;
  needle?: string;
}) {
  const tools = message.tools ?? [];
  const failures = tools.filter((tool) => tool.ok === false).length;
  return (
    <div className="tools-line">
      <button
        type="button"
        className="tools-line__toggle"
        aria-expanded={unfolded}
        onClick={onToggle}
        aria-label={[toolSummary(message), failures > 0 ? sessionsCopy.transcript.failures(failures) : null]
          .filter(Boolean)
          .join(', ')}
      >
        <Glyph name="tools" size={14} />
        <span className="tools-line__summary">{toolSummary(message)}</span>
        {failures > 0 ? (
          <span className="tools-line__failures">
            <Glyph name="failed" size={12} />
            {sessionsCopy.transcript.failures(failures)}
          </span>
        ) : null}
        <Glyph name="chevronUp" size={11} className={`tools-line__chevron${unfolded ? '' : ' is-flipped'}`} />
      </button>
      {unfolded ? (
        <div className="tools-line__body">
          <ul>
            {tools.map((tool, index) => (
              <ToolRow key={index} tool={tool} needle={needle} />
            ))}
          </ul>
          {showsRetentionNote ? <p className="tools-line__note">{sessionsCopy.transcript.toolsNotKept}</p> : null}
        </div>
      ) : null}
    </div>
  );
}

/**
 * A sub-agent launched in this turn, as a card: "Agent : <description>" with its state, type,
 * message count and latest activity; it opens the sub-agent's own transcript. `detail` is the
 * session's entry for it, absent while the session's detail is not read yet.
 */
export function AgentLink({ agent, detail, onOpen }: { agent: MessageAgent; detail?: SessionAgent; onOpen: () => void }) {
  const copy = sessionsCopy.agent;
  const state = agentWorkStatus(detail?.state);
  const activity = typeof detail?.activity === 'string' ? detail.activity.trim() : '';
  return (
    <button type="button" className="agent-link" onClick={onOpen} title={copy.hint}>
      <span className="agent-link__icon">{state ? <StatusGlyph work={state} decorative /> : <Glyph name="branch" size={16} />}</span>
      <span className="agent-link__main">
        <span className="agent-link__title">{copy.title(agent.description ?? agent.type ?? agent.stream)}</span>
        <span className="agent-link__meta t-footnote t-secondary">
          {agent.type ? <span className="t-mono">{agent.type}</span> : null}
          {state ? <span>{commonCopy.work[state]}</span> : null}
          {detail ? <span>{copy.messages(detail.messages)}</span> : null}
        </span>
        {activity ? (
          <span className="agent-link__activity t-mono" data-hub-content>
            <span className="visually-hidden">{copy.activity} : </span>
            {activity}
          </span>
        ) : null}
      </span>
      <span className="agent-link__open t-footnote">
        {copy.open}
        <Glyph name="arrowRight" size={12} />
      </span>
    </button>
  );
}

/** A shell output folds sooner than prose: about the height of the folded box. */
const OUTPUT_FOLD_LINES = 15;
const OUTPUT_FOLD_CHARS = 1500;

export function isLongOutput(text: string | null): boolean {
  if (!text) return false;
  return text.length > OUTPUT_FOLD_CHARS || text.split('\n').length > OUTPUT_FOLD_LINES;
}

/** What a `!` command printed (`shell_output`), right under its capsule; a failed exit is tinted. */
export function ShellOutputBlock({
  message,
  needle,
  unfolded,
  onToggleFold,
}: {
  message: Message;
  needle?: string;
  unfolded: boolean;
  onToggleFold: () => void;
}) {
  const failed = message.ok === false;
  const text = message.text ?? '';
  return (
    <div className={`shell-output${failed ? ' shell-output--failed' : ''}`}>
      <p className="shell-output__label">
        <Glyph name={failed ? 'failed' : 'terminal'} size={12} />
        {failed ? sessionsCopy.transcript.shellFailed : sessionsCopy.transcript.shellOutput}
      </p>
      {text ? (
        <Foldable long={isLongOutput(text)} unfolded={unfolded} onToggle={onToggleFold}>
          <pre className="shell-output__text t-mono" data-hub-content>
            <MarkedText text={text} needle={needle} />
          </pre>
        </Foldable>
      ) : (
        <p className="shell-output__empty t-footnote t-secondary">{sessionsCopy.transcript.shellEmpty}</p>
      )}
    </div>
  );
}

/** "Question" and "Plan" answers: a labelled inset block. */
export function LabelledAnswer({
  message,
  context,
  unfolded,
  onToggleFold,
}: {
  message: Message;
  context: BlockContext;
  unfolded: boolean;
  onToggleFold: () => void;
}) {
  const title =
    message.kind === 'question'
      ? sessionsCopy.transcript.question
      : message.kind === 'plan'
        ? sessionsCopy.transcript.plan
        : sessionsCopy.transcript.answer;
  return (
    <div className="answer-block">
      <p className="answer-block__label">{title}</p>
      {message.text ? (
        <ReplyBlock text={message.text} context={context} unfolded={unfolded} onToggleFold={onToggleFold} />
      ) : null}
    </div>
  );
}

/** "Contexte compacté" as a divider, "Tour de 4 min 12" and away summaries as captions. */
export function Marker({ message, needle }: { message: Message; needle?: string }) {
  if (message.kind === 'compact') {
    return (
      <div className="marker marker--compact" role="separator">
        <span className="marker__line" />
        <span className="marker__text">
          <Glyph name="compact" size={12} />
          {sessionsCopy.transcript.compact}
        </span>
        <span className="marker__line" />
      </div>
    );
  }
  if (message.kind === 'turn') {
    if (message.duration_ms === null) return null;
    return <p className="marker marker--turn">{sessionsCopy.transcript.turn(formatDuration(message.duration_ms / 1000))}</p>;
  }
  if (message.kind === 'away' && message.text) {
    return (
      <p className="marker marker--away" data-hub-content>
        <MarkedText text={message.text} needle={needle} />
      </p>
    );
  }
  return null;
}
