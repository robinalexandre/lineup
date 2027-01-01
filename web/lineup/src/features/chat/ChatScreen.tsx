/**
 * `/chat`: the conversation with the assistant (docs/hub-api.md §20). The thread scrolls,
 * stuck to its end while the user reads the end; the composer stays at the bottom. What
 * waits for the user's go is a card in the thread; what waits in another chat (WhatsApp,
 * Telegram) is listed above it, only when the user opens it.
 */

import { useEffect, useLayoutEffect, useMemo, useRef, useState, type DragEvent, type MouseEvent } from 'react';
import type { ChatMessage, Chosen, Decision, Proposal, Thread } from '../../api/chat';
import { Banner } from '../../design/components';
import { Icon } from '../../design/Icon';
import { JumpToBottom } from '../../design/JumpToBottom';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useOnline } from '../../shared/hooks';
import { useNow } from '../../shared/hooks';
import { clockOf, entries, lastSeq, unreadAfter } from './chatModel';
import { Composer, type ComposerHandle } from './Composer';
import { chatCopy } from './copy';
import { MessageView, Steps } from './parts';
import { ProposalCard } from './ProposalCard';
import { useChat } from './useChat';
import { listProposals, takesReactions } from '../../api/chat';
import { hub } from '../../api/hub';
import { useSession } from '../../auth/session';
import { LinkGuardContext } from '../handoffs/Markdown';
import { useAssistantActivity } from './activity';
import { AssistantCardTitle } from './AssistantCard';
import { useFaceExpression } from './expression';
import { FloatingFace } from './FloatingFace';
import type { AttachedScreen } from '../../shared/screenContext';
import { useChatLinks } from './ChatLinks';
import { useSearchParams } from 'react-router';
import { useLoginFill } from '../settings/useLoginFill';
import { featuresCopy } from '../settings/copy';
import { ModelSwitch } from '../models/ModelSwitch';
import './chat.css';

/** `panel`: the chat opened over another screen (`ChatPanel`), with what that screen shows. */
export function ChatScreen({ panel }: { panel?: { screen: AttachedScreen | null; onClose: () => void } }) {
  const chat = useChat();
  const [recording, setRecording] = useState(false);
  const activity = useAssistantActivity(chat, recording);
  const expression = useFaceExpression(chat, activity);
  const online = useOnline();
  const list = useRef<HTMLDivElement>(null);
  const rowsBox = useRef<HTMLDivElement>(null);
  /** The thread keeps to its end: until the reader scrolls up or unfolds something. */
  const follows = useRef(true);
  const lastTop = useRef(0);
  const composer = useRef<ComposerHandle>(null);
  const [atEnd, setAtEnd] = useState(true);
  const [unread, setUnread] = useState(0);
  const [dragging, setDragging] = useState(false);
  const [loadingOlder, setLoadingOlder] = useState(false);
  const rows = useMemo(() => entries(chat.messages, chat.state.turn), [chat.messages, chat.state.turn]);
  const lastId = chat.messages[chat.messages.length - 1]?.id;
  /** The last message the reader has seen: the ones after it are unread while they scroll up. */
  const seen = useRef(lastSeq(chat.messages));
  const markSeen = () => {
    seen.current = lastSeq(chat.messages);
    setUnread(0);
  };
  // The fill link under a reply asking for a login: the dialog over the chat; once filled,
  // the chat tells the assistant, which goes on with the site.
  const fill = useLoginFill({
    fromChat: true,
    onFilled: (answer, site, passwordSent) => {
      const emailOnly = passwordSent && !answer.filled.includes('password');
      void chat.send(emailOnly ? featuresCopy.fill.chatEmailOnly(site) : featuresCopy.fill.chatDone(site), []);
    },
    onWaitingCode: (site) => void chat.send(featuresCopy.fill.chatWaitingCode(site), []),
  });
  const links = useChatLinks(chat.messages, { onFill: () => void fill.start() });
  const [params, setParams] = useSearchParams();
  useEffect(() => {
    if (params.get('fill') !== '1') return;
    setParams({}, { replace: true });
    void fill.start();
    // Once, as the page opens on /fill.
  }, [params]);
  const [replyTo, setReplyTo] = useState<ChatMessage | null>(null);
  const byId = useMemo(() => new Map(chat.messages.map((m) => [m.id, m])), [chat.messages]);
  const reply = (message: ChatMessage) => {
    setReplyTo(message);
    composer.current?.focus();
  };

  const shown = useRef(0);
  const { device } = useSession();
  const stickToEnd = (element: HTMLElement) => {
    element.scrollTop = element.scrollHeight;
    lastTop.current = element.scrollTop;
  };

  useLayoutEffect(() => {
    const element = list.current;
    if (!element) return;
    // What the user sends from here is theirs to see, even sent from further up.
    const before = shown.current;
    shown.current = lastSeq(chat.messages) ?? 0;
    if (chat.messages.some((m) => m.seq > before && m.role === 'user' && m.device === device?.id)) follows.current = true;
    if (follows.current) {
      stickToEnd(element);
      markSeen();
    } else {
      setUnread(unreadAfter(chat.messages, seen.current));
    }
    // Only a new last message, or the working dots, move the view.
  }, [lastId, chat.state.working]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && chat.state.working && chat.state.turn) void chat.stop();
      else if (event.key === 'Escape' && panel && !event.defaultPrevented) panel.onClose();
      if (event.key === '/' && document.activeElement === document.body) {
        event.preventDefault();
        composer.current?.focus();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [chat, panel]);

  const onScroll = () => {
    const element = list.current;
    if (!element) return;
    const end = element.scrollHeight - element.scrollTop - element.clientHeight < 48;
    // Only going up leaves the end: the browser also scrolls down by itself, to keep a line in
    // place while a message grows above it.
    follows.current = end || (follows.current && element.scrollTop >= lastTop.current);
    lastTop.current = element.scrollTop;
    setAtEnd(follows.current);
    if (follows.current) markSeen();
  };

  // The keyboard, the working line or the composer change the thread's height, and a message
  // can grow in place (a picture, a transcript, a card answered): none of them scrolls.
  const unfolding = useRef(false);
  const resized = useRef(onScroll);
  resized.current = () => {
    const element = list.current;
    if (element && follows.current && !unfolding.current) stickToEnd(element);
    onScroll();
  };
  useEffect(() => {
    if (!list.current || !rowsBox.current || typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(() => resized.current());
    observer.observe(list.current);
    observer.observe(rowsBox.current);
    return () => observer.disconnect();
  }, []);

  /** What unfolds opens under the pointer: the thread stays put, even for a reader at its end. */
  const holdForUnfold = (event: MouseEvent) => {
    if (!(event.target instanceof Element) || !event.target.closest('[aria-expanded]')) return;
    follows.current = false;
    unfolding.current = true;
    // The frame after the one that lays it out.
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        resized.current();
        unfolding.current = false;
      }),
    );
  };

  const toEnd = () => {
    markSeen();
    const element = list.current;
    if (element) element.scrollTo({ top: element.scrollHeight, behavior: 'smooth' });
  };

  const older = async () => {
    const element = list.current;
    const before = element?.scrollHeight ?? 0;
    setLoadingOlder(true);
    try {
      await chat.loadOlder();
    } finally {
      setLoadingOlder(false);
      requestAnimationFrame(() => {
        if (element) element.scrollTop += element.scrollHeight - before;
      });
    }
  };

  const decide = (decision: Decision, items: Chosen[]) => chat.decide(decision, items);

  const onDrop = (event: DragEvent) => {
    event.preventDefault();
    setDragging(false);
    composer.current?.addFiles([...event.dataTransfer.files]);
  };

  // Files pasted while nothing is being typed elsewhere join the message too.
  useEffect(() => {
    const onPaste = (event: ClipboardEvent) => {
      if (event.defaultPrevented || document.querySelector('[aria-modal="true"]')) return;
      if (event.target instanceof Element && event.target.closest('input, textarea, [contenteditable="true"]')) return;
      const pasted = [...(event.clipboardData?.files ?? [])];
      if (!pasted.length) return;
      event.preventDefault();
      composer.current?.addFiles(pasted);
      composer.current?.focus();
    };
    window.addEventListener('paste', onPaste);
    return () => window.removeEventListener('paste', onPaste);
  }, []);

  const elsewhere = chat.threads.filter((t) => t.id !== 'lineup' && t.pending > 0);

  return (
    <section
      className={`chat${dragging ? ' chat--dragging' : ''}`}
      aria-labelledby="chat-title"
      onDragOver={(event) => {
        if (event.dataTransfer.types.includes('Files')) {
          event.preventDefault();
          setDragging(true);
        }
      }}
      onDragLeave={(event) => {
        if (event.currentTarget === event.target) setDragging(false);
      }}
      onDrop={onDrop}
    >
      <header className="chat__head">
        <h1 id="chat-title" className="visually-hidden">
          {chatCopy.title}
        </h1>
        <AssistantCardTitle activity={activity} expression={expression} />
        {panel ? (
          <button type="button" className="button button--icon chat__close" aria-label={chatCopy.panel.close} title={chatCopy.panel.close} onClick={panel.onClose}>
            <Icon name="close" size={17} />
          </button>
        ) : null}
        <WorkingLine working={chat.state.working} since={chat.state.since} progress={chat.state.progress} onStop={chat.stop} />
      </header>
      {!online ? (
        <div className="chat__banner">
          <Banner icon="offline">{chatCopy.offline}</Banner>
        </div>
      ) : chat.mode === 'polling' ? (
        <div className="chat__banner">
          <Banner tone="amber" icon="info">
            {chatCopy.polling}
          </Banner>
        </div>
      ) : null}
      {elsewhere.map((thread) => (
        <Elsewhere key={thread.id} thread={thread} onDecide={chat.decide} />
      ))}
      <div className="chat__stage">
        <div
          ref={list}
          className="chat__thread"
          role="log"
          aria-live="polite"
          aria-relevant="additions"
          aria-label={chatCopy.title}
          onScroll={onScroll}
          onClickCapture={holdForUnfold}
          tabIndex={0}
        >
          <div ref={rowsBox}>
            {chat.older !== null ? (
              <PendingButton className="button--plain chat__older" onClick={() => void older()} pending={loadingOlder}>
                {loadingOlder ? chatCopy.loadingOlder : chatCopy.older}
              </PendingButton>
            ) : null}
            {chat.failed ? (
              <div className="chat__empty">
                <p>{chatCopy.loadFailed}</p>
                <button type="button" className="button" onClick={chat.retry}>
                  {chatCopy.retry}
                </button>
              </div>
            ) : chat.loaded && !chat.messages.length ? (
              <div className="chat__empty">
                <Icon name="chat" size={28} />
                <h2 className="t-headline">{chatCopy.empty.title}</h2>
                <p className="t-secondary">{chatCopy.empty.body}</p>
              </div>
            ) : null}
            {rows.map((row) =>
              row.kind === 'steps' ? (
                <Steps key={row.id} steps={row.steps} live={row.live} />
              ) : (
                <LinkGuardContext.Provider key={row.message.id} value={links.guardFor(row.message)}>
                  <MessageView
                    message={row.message}
                    first={row.first}
                    quoted={row.message.reply_to ? byId.get(row.message.reply_to) : undefined}
                    onReply={reply}
                    onReact={takesReactions() ? chat.react : undefined}
                    onDecide={decide}
                    onAnswer={chat.answer}
                  />
                </LinkGuardContext.Provider>
              ),
            )}
            {chat.state.working ? (
              <div className="chat-typing" role="status" aria-label={chatCopy.working.label}>
                <span />
                <span />
                <span />
              </div>
            ) : null}
          </div>
        </div>
        {panel ? null : <FloatingFace activity={activity} expression={expression} />}
      </div>
      <JumpToBottom visible={!atEnd} unread={unread} label={commonCopy.jumpToLatest} onClick={toEnd} className="chat__jump" />

      {dragging ? (
        <div className="chat__drop" aria-hidden="true">
          <Icon name="paperclip" size={22} />
          {chatCopy.composer.dropHere}
        </div>
      ) : null}
      <ModelSwitch />
      <Composer
        ref={composer}
        onSend={(text, files, to, context) => chat.send(text, files, to, context)}
        screen={panel?.screen}
        replyTo={replyTo}
        onCancelReply={() => setReplyTo(null)}
        onStop={() => void chat.stop()}
        working={chat.state.working}
        voice={chat.thread?.voice}
        onRecording={setRecording}
        disabled={!online || chat.failed}
      />
      {links.dialog}
      {fill.dialog}
    </section>
  );
}

function WorkingLine({
  working,
  since,
  progress,
  onStop,
}: {
  working: boolean;
  since: string | null;
  progress: string | null;
  onStop: () => Promise<void>;
}) {
  const now = useNow(1000);
  if (!working) return null;
  const started = since ? Date.parse(since) : NaN;
  const elapsed = Number.isFinite(started) ? (now.getTime() - started) / 1000 : 0;
  return (
    <div className="chat__working" role="status">
      <span className="chat__working-dot" aria-hidden="true" />
      <span className="t-footnote">
        {chatCopy.working.label}
        {elapsed > 0 ? ` · ${clockOf(elapsed)}` : ''}
        {progress ? <span className="chat__working-progress"> · {progress}</span> : null}
      </span>
      <button
        type="button"
        className="button button--plain chat__stop"
        onClick={() => void onStop()}
        aria-keyshortcuts="Escape"
        title={chatCopy.working.stopHint}
      >
        <Icon name="stop" size={13} />
        {chatCopy.working.stop}
      </button>
    </div>
  );
}

/** What waits in another chat: listed on demand, approved there by the same rules. */
function Elsewhere({
  thread,
  onDecide,
}: {
  thread: Thread;
  onDecide: (decision: Decision, items: Chosen[], thread?: string) => Promise<unknown>;
}) {
  const [open, setOpen] = useState(false);
  const [proposals, setProposals] = useState<Proposal[] | null>(null);
  const load = async () => setProposals((await listProposals(hub, thread.id)).proposals);
  return (
    <div className="chat__elsewhere">
      <button
        type="button"
        className="chat__elsewhere-toggle t-footnote"
        aria-expanded={open}
        onClick={() => {
          setOpen((v) => !v);
          if (!open) void load();
        }}
      >
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />
        {chatCopy.other.waiting(thread.pending, thread.label)}
      </button>
      {open && proposals ? (
        <ProposalCard
          title={thread.label}
          note={chatCopy.other.note(thread.label)}
          items={proposals.map((p) => ({
            number: p.number,
            rev: p.rev,
            summary: p.summary,
            short: p.short,
            read: p.read,
            status: 'pending',
            note: null,
            proof: p.proof,
            email: p.email,
            hold: p.hold ?? null,
            undo_until: p.undo_until ?? null,
          }))}
          onDecide={async (decision, items) => {
            try {
              return await onDecide(decision, items, thread.id);
            } finally {
              await load();
            }
          }}
        />
      ) : null}
    </div>
  );
}
