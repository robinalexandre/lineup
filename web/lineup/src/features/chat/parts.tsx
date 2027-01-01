/** One message of the thread, by kind (docs/hub-api.md §20.2), and what it carries. */

import { useEffect, useRef, useState, type PointerEvent } from 'react';
import { canReact, chatFile, jobOf, REACTIONS, type ChatFile, type ChatMessage, type Chosen, type Decision, type JobReport } from '../../api/chat';
import { hub } from '../../api/hub';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { clock, parseInstant } from '../../shared/format';
import { Markdown } from '../handoffs/Markdown';
import { clockOf, size } from './chatModel';
import { chatCopy } from './copy';
import { ProposalCard } from './ProposalCard';
import { saveFile } from './saveFile';
import { Unfold } from './Unfold';

/** A file of the thread, fetched with the token like any call, kept as a blob and its object URL. */
function useFileBlob(file: ChatFile | null): { blob: Blob; url: string } | null {
  const [loaded, setLoaded] = useState<{ blob: Blob; url: string } | null>(null);
  useEffect(() => {
    if (!file) return;
    let made: string | null = null;
    let live = true;
    chatFile(hub, file.sha256)
      .then((blob) => {
        if (!live) return;
        made = URL.createObjectURL(blob);
        setLoaded({ blob, url: made });
      })
      .catch(() => undefined);
    return () => {
      live = false;
      if (made) URL.revokeObjectURL(made);
    };
  }, [file]);
  return loaded;
}

function useFileUrl(file: ChatFile | null): string | null {
  return useFileBlob(file)?.url ?? null;
}

function ImageFile({ file }: { file: ChatFile }) {
  const loaded = useFileBlob(file);
  return (
    <div className="chat-image">
      <a href={loaded?.url} target="_blank" rel="noopener noreferrer" aria-label={file.name}>
        {loaded ? <img src={loaded.url} alt={file.name} loading="lazy" /> : <span className="chat-image__placeholder" />}
      </a>
      {loaded ? (
        <button
          type="button"
          className="chat-image__save button button--icon"
          aria-label={chatCopy.files.save(file.name)}
          title={chatCopy.files.save(file.name)}
          onClick={() => void saveFile(loaded.blob, file.name)}
        >
          <Icon name="download" size={14} />
        </button>
      ) : null}
    </div>
  );
}

/** A document of the thread: a tap shares or downloads it, as many times as wanted. */
function DocumentFile({ file }: { file: ChatFile }) {
  const kept = useRef<Blob | null>(null);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const open = async () => {
    if (busy) return;
    setFailed(false);
    if (!kept.current) {
      setBusy(true);
      try {
        kept.current = await chatFile(hub, file.sha256);
      } catch {
        setFailed(true);
        return;
      } finally {
        setBusy(false);
      }
    }
    await saveFile(kept.current, file.name);
  };
  return (
    <div className="chat-file-wrap">
      <button
        type="button"
        className="chat-file"
        onClick={() => void open()}
        aria-busy={busy}
        aria-label={`${chatCopy.files.save(file.name)}, ${size(file.size)}`}
      >
        <Icon name={busy ? 'running' : 'download'} size={14} />
        <span className="chat-file__name">{file.name}</span>
        <span className="chat-file__size t-caption">{size(file.size)}</span>
      </button>
      {failed ? (
        <p className="chat-file__failed t-footnote" role="alert">
          {chatCopy.files.failed}
        </p>
      ) : null}
    </div>
  );
}

export function AudioPlayer({ file }: { file: ChatFile }) {
  const url = useFileUrl(file);
  const audio = useRef<HTMLAudioElement>(null);
  const [playing, setPlaying] = useState(false);
  const [time, setTime] = useState(0);
  const [length, setLength] = useState(0);
  const toggle = () => {
    const element = audio.current;
    if (!element) return;
    if (element.paused) void element.play().catch(() => setPlaying(false));
    else element.pause();
  };
  return (
    <div className="chat-audio">
      <button
        type="button"
        className="chat-audio__play button button--icon"
        onClick={toggle}
        disabled={!url}
        aria-label={playing ? chatCopy.voice.pause : chatCopy.voice.play}
      >
        <Icon name={playing ? 'pause' : 'play'} size={14} />
      </button>
      <div className="chat-audio__track" aria-hidden="true">
        <span style={{ width: length ? `${(time / length) * 100}%` : '0%' }} />
      </div>
      <span className="chat-audio__time t-caption">{clockOf(playing || time ? time : length)}</span>
      {url ? (
        <audio
          ref={audio}
          src={url}
          preload="metadata"
          onPlay={() => setPlaying(true)}
          onPause={() => setPlaying(false)}
          onEnded={() => {
            setPlaying(false);
            setTime(0);
          }}
          onTimeUpdate={(event) => setTime(event.currentTarget.currentTime)}
          onLoadedMetadata={(event) => {
            const value = event.currentTarget.duration;
            if (Number.isFinite(value)) setLength(value);
          }}
        />
      ) : null}
    </div>
  );
}

function Files({ files }: { files: ChatFile[] }) {
  if (!files.length) return null;
  return (
    <div className="chat-files">
      {files.map((file) =>
        file.mimetype.startsWith('image/') ? (
          <ImageFile key={file.sha256} file={file} />
        ) : file.mimetype.startsWith('audio/') ? (
          <AudioPlayer key={file.sha256} file={file} />
        ) : (
          <DocumentFile key={file.sha256} file={file} />
        ),
      )}
    </div>
  );
}

const THREAD_LABELS: Record<string, string> = { whatsapp: 'WhatsApp', telegram: 'Telegram' };

/** The name of a chat a question was also asked in, as its app spells it. */
export function threadLabel(thread: string): string {
  return THREAD_LABELS[thread] ?? thread.charAt(0).toUpperCase() + thread.slice(1);
}

function ChoiceView({ message, onAnswer }: { message: ChatMessage; onAnswer: (id: string, selected: string[]) => Promise<void> }) {
  const choice = message.choice!;
  const [picked, setPicked] = useState<string[]>([]);
  const [sending, setSending] = useState(false);
  const answered = choice.answered;
  const [sentOption, setSentOption] = useState<string | null>(null);
  const send = async (selected: string[]) => {
    if (!selected.length || sending) return;
    setSending(true);
    try {
      await onAnswer(choice.id, selected);
    } finally {
      setSending(false);
    }
  };
  return (
    <fieldset className="chat-choice" disabled={answered !== null || sending}>
      <legend className="chat-choice__question">{choice.question}</legend>
      <div className="chat-choice__options">
        {choice.options.map((option) => {
          const chosen = answered?.includes(option) ?? picked.includes(option);
          if (!choice.multiple) {
            return (
              <button
                key={option}
                type="button"
                className={`chat-choice__option${chosen ? ' is-chosen' : ''}`}
                aria-pressed={chosen}
                aria-busy={(sending && sentOption === option) || undefined}
                onClick={() => {
                  setSentOption(option);
                  void send([option]);
                }}
              >
                {sending && sentOption === option ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
                {option}
              </button>
            );
          }
          return (
            <label key={option} className={`chat-choice__option${chosen ? ' is-chosen' : ''}`}>
              <input
                type="checkbox"
                checked={chosen}
                onChange={() =>
                  setPicked((current) => (current.includes(option) ? current.filter((o) => o !== option) : [...current, option]))
                }
              />
              {option}
            </label>
          );
        })}
      </div>
      {choice.multiple && answered === null ? (
        <PendingButton className="button--primary" onClick={() => void send(picked)} pending={sending} expecting="seconds" disabled={!picked.length && !sending}>
          {chatCopy.choice.send}
        </PendingButton>
      ) : null}
      {answered ? <p className="t-caption t-secondary">{chatCopy.choice.answered(answered.join(', '))}</p> : null}
      {choice.thread ? <p className="t-caption t-secondary">{chatCopy.choice.elsewhere(threadLabel(choice.thread))}</p> : null}
    </fieldset>
  );
}

/** What a reply shows of the message it quotes: its words, else its transcript, else what it holds. */
export function quoteText(message: ChatMessage): string {
  const words = (message.text || message.transcript || message.items.map((item) => item.summary).join(' ')).replace(/\s+/g, ' ').trim();
  return words || chatCopy.composer.quotedOther;
}

export function whoSaid(message: ChatMessage): string {
  return message.role === 'user' ? chatCopy.you : chatCopy.assistant;
}

const HOLD_MS = 500;

/**
 * Reply to a message: a button shown on hover or focus, and a long press on a touch screen.
 * Where the message takes a reaction, the long press opens the emojis (`onHold`), the reply
 * beside them.
 */
function useReply(message: ChatMessage, onReply: ((message: ChatMessage) => void) | undefined, onHold?: () => void) {
  const timer = useRef<number | null>(null);
  const cancel = () => {
    if (timer.current !== null) window.clearTimeout(timer.current);
    timer.current = null;
  };
  useEffect(() => cancel, []);
  if (!onReply || message.kind === 'notice') return { button: null, press: {} };
  const button = (
    <button
      type="button"
      className="chat-message__reply button button--icon"
      onClick={() => onReply(message)}
      aria-label={chatCopy.composer.reply}
      title={chatCopy.composer.reply}
    >
      <Icon name="reply" size={14} />
    </button>
  );
  const press = {
    onPointerDown: (event: PointerEvent<HTMLElement>) => {
      if (event.pointerType === 'mouse') return;
      cancel();
      timer.current = window.setTimeout(() => {
        timer.current = null;
        if (onHold) onHold();
        else onReply(message);
      }, HOLD_MS);
    },
    onPointerUp: cancel,
    onPointerMove: cancel,
    onPointerCancel: cancel,
  };
  return { button, press };
}

type React = (message: ChatMessage, emoji: string | null) => Promise<void>;

/** The user's emoji on a message of the assistant's: put, changed or taken back. */
function useReaction(message: ChatMessage, onReact: React | undefined, onReply: ((message: ChatMessage) => void) | undefined) {
  const [open, setOpen] = useState(false);
  const root = useRef<HTMLElement>(null);
  const picker = useRef<HTMLDivElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  useEffect(() => {
    if (!open) return;
    picker.current?.querySelector<HTMLElement>('button')?.focus();
    const onDown = (event: MouseEvent) => {
      if (!root.current?.contains(event.target as Node)) setOpen(false);
    };
    document.addEventListener('mousedown', onDown);
    return () => document.removeEventListener('mousedown', onDown);
  }, [open]);
  const mine = message.reaction ?? null;
  const takes = onReact !== undefined && canReact(message);
  const toggle = () => {
    opener.current = document.activeElement as HTMLElement | null;
    setOpen((value) => !value);
  };
  const close = () => {
    setOpen(false);
    opener.current?.focus();
  };
  const button = takes ? (
    <button
      type="button"
      className="chat-message__react button button--icon"
      onClick={toggle}
      aria-expanded={open}
      aria-label={chatCopy.reaction.add}
      title={chatCopy.reaction.add}
    >
      <Icon name="smile" size={14} />
    </button>
  ) : null;
  const shown = (
    <>
      {takes && open ? (
        <div
          ref={picker}
          className="chat-reactions"
          role="group"
          aria-label={chatCopy.reaction.add}
          onKeyDown={(event) => {
            if (event.key !== 'Escape') return;
            event.stopPropagation();
            close();
          }}
        >
          {REACTIONS.map((emoji) => (
            <button
              key={emoji}
              type="button"
              className="chat-reactions__emoji"
              aria-label={chatCopy.reaction.names[emoji]}
              aria-pressed={mine === emoji}
              onClick={() => {
                close();
                void onReact(message, mine === emoji ? null : emoji);
              }}
            >
              {emoji}
            </button>
          ))}
          {onReply ? (
            <button
              type="button"
              className="chat-reactions__reply button button--icon"
              aria-label={chatCopy.composer.reply}
              title={chatCopy.composer.reply}
              onClick={() => {
                setOpen(false);
                onReply(message);
              }}
            >
              <Icon name="reply" size={16} />
            </button>
          ) : null}
        </div>
      ) : null}
      {takes && mine ? (
        <button
          type="button"
          className="chat-reaction chat-reaction--mine"
          aria-expanded={open}
          aria-label={chatCopy.reaction.yours(chatCopy.reaction.names[mine] ?? mine)}
          onClick={toggle}
        >
          {mine}
        </button>
      ) : mine ? (
        <span className="chat-reaction" role="img" aria-label={chatCopy.reaction.theirs(chatCopy.reaction.names[mine] ?? mine)}>
          {mine}
        </span>
      ) : null}
    </>
  );
  return { root, button, shown, hold: takes ? () => setOpen(true) : undefined };
}

function Quote({ message }: { message: ChatMessage }) {
  return (
    <blockquote className="chat-quote">
      <span className="chat-quote__who t-caption">{whoSaid(message)}</span>
      <span className="chat-quote__text t-footnote">{quoteText(message)}</span>
    </blockquote>
  );
}

/** A coding job's report: its title and state, what it asks of the user and its pull request; the rest folded. */
function JobReportView({ job }: { job: JobReport }) {
  const number = job.pullRequest?.match(/\/(?:pull|merge_requests)\/(\d+)/)?.[1];
  const alone = job.detail === job.needs || job.detail === job.pullRequest;
  return (
    <>
      <p className="chat-report__head">{job.head}</p>
      {job.needs ? (
        <div className="chat-report__needs">
          <p className="chat-report__needs-label t-footnote">{chatCopy.job.needs}</p>
          <Markdown source={job.needs} links />
        </div>
      ) : null}
      {job.pullRequest ? <Markdown source={`[${chatCopy.job.pullRequest(number)}](${job.pullRequest})`} links /> : null}
      {job.detail && !alone ? (
        <Unfold about={job.head}>
          <Markdown source={job.detail} links />
        </Unfold>
      ) : null}
    </>
  );
}

export interface MessageProps {
  message: ChatMessage;
  first: boolean;
  quoted?: ChatMessage;
  onReply?: (message: ChatMessage) => void;
  /** Absent where the hub keeps no reactions. */
  onReact?: React;
  onDecide: (decision: Decision, items: Chosen[]) => Promise<unknown>;
  onAnswer: (id: string, selected: string[]) => Promise<void>;
}

export function MessageView({ message, first, quoted, onReply, onReact, onDecide, onAnswer }: MessageProps) {
  const time = parseInstant(message.created_at);
  const stamp = time ? <time dateTime={message.created_at}>{clock(time)}</time> : null;
  const reaction = useReaction(message, onReact, onReply);
  const reply = useReply(message, onReply, reaction.hold);
  if (message.kind === 'notice') {
    return (
      <div className="chat-notice t-footnote" role="note">
        <Icon name="info" size={13} />
        <span>{message.text}</span>
      </div>
    );
  }
  if (message.role === 'user') {
    return (
      <article className="chat-message chat-message--user" aria-label={chatCopy.you} {...reply.press}>
        <div className="chat-message__line">
          {reply.button}
          <div className="chat-bubble">
            {quoted ? <Quote message={quoted} /> : null}
            <Files files={message.files} />
            {message.kind === 'voice' ? (
              <p className="chat-transcript t-footnote">
                {message.transcript ? message.transcript : <span className="t-secondary">{chatCopy.voice.transcribing}</span>}
              </p>
            ) : null}
            {message.text ? <p className="chat-bubble__text">{message.text}</p> : null}
          </div>
        </div>
        {reaction.shown}
        <span className="chat-message__meta t-caption">{stamp}</span>
      </article>
    );
  }
  const job = message.kind === 'report' ? jobOf(message) : null;
  const body =
    job ? (
      <>
        <Files files={message.files} />
        <JobReportView job={job} />
      </>
    ) : message.kind === 'proposals' ? (
      <ProposalCard items={message.items} onDecide={onDecide} />
    ) : message.kind === 'choice' && message.choice ? (
      <ChoiceView message={message} onAnswer={onAnswer} />
    ) : (
      <>
        <Files files={message.files} />
        {message.kind === 'voice' && message.transcript ? (
          <p className="chat-transcript t-footnote">
            <span className="t-secondary">{chatCopy.voice.transcript} · </span>
            {message.transcript}
          </p>
        ) : null}
        {message.text ? <Markdown source={message.text} links /> : null}
      </>
    );
  return (
    <article
      ref={reaction.root}
      className={`chat-message chat-message--assistant chat-message--${message.kind}${message.reply_to ? ' is-reply' : ''}`}
      aria-label={chatCopy.assistant}
      {...reply.press}
    >
      {reply.button}
      {reaction.button}
      {quoted ? <Quote message={quoted} /> : null}
      {first ? (
        <header className="chat-message__who t-footnote">
          <Icon name="sparkles" size={13} />
          <span>{chatCopy.assistant}</span>
          {stamp}
        </header>
      ) : null}
      {message.kind === 'report' ? (
        <div className="chat-report">
          <Icon name="report" size={14} />
          <div>{body}</div>
        </div>
      ) : message.kind === 'result' ? (
        <div className="chat-result">
          <Icon name="reply" size={14} />
          <div>{body}</div>
        </div>
      ) : (
        body
      )}
      {reaction.shown}
    </article>
  );
}

export function Steps({ steps, live }: { steps: ChatMessage[]; live: boolean }) {
  const [open, setOpen] = useState(false);
  if (live) {
    return (
      <ol className="chat-steps chat-steps--live" aria-label={chatCopy.steps(steps.length)}>
        {steps.map((step) => (
          <li key={step.id} className="t-footnote">
            {step.text}
          </li>
        ))}
      </ol>
    );
  }
  return (
    <div className="chat-steps">
      <button type="button" className="chat-steps__toggle t-footnote" aria-expanded={open} onClick={() => setOpen((v) => !v)}>
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />
        {chatCopy.steps(steps.length)}
      </button>
      {open ? (
        <ol>
          {steps.map((step) => (
            <li key={step.id} className="t-footnote">
              {step.text}
            </li>
          ))}
        </ol>
      ) : null}
    </div>
  );
}
