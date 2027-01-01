/**
 * The thread as the screen sees it: history first, then the event stream (reopened when
 * the server closes it), and polling when the stream cannot be had (§20.4).
 */

import type { ScreenContext } from '../../shared/screenContext';
import { useCallback, useEffect, useRef, useState } from 'react';
import {
  answerChoice,
  cancelTurn,
  decide,
  getChat,
  listMessages,
  listProposals,
  reactTo,
  readChatStream,
  sendMessage,
  type ChatEvent,
  type ChatMessage,
  type Chosen,
  type Decision,
  type Proposal,
  type Thread,
  type ThreadState,
  type TurnStatus,
  type Upload,
} from '../../api/chat';
import { hub } from '../../api/hub';
import { tokenStore } from '../../auth/tokenStore';
import { rollbackLine } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { lastSeq, merge } from './chatModel';
import { chatCopy } from './copy';

/** Timings, shortened by the tests. */
export const chatTiming = { retryMs: 1000, maxRetryMs: 15_000, pollMs: 3000, failuresBeforePolling: 2 };

const IDLE: ThreadState = { working: false, turn: null, since: null, progress: null };

export interface ChatState {
  messages: ChatMessage[];
  loaded: boolean;
  failed: boolean;
  older: number | null;
  state: ThreadState;
  thread: Thread | null;
  threads: Thread[];
  proposals: Proposal[];
  mode: 'connecting' | 'live' | 'polling';
  /** How the last turn seen live ended: the face in the title shows a failure once (activity.ts). */
  ended: { turn: string; status: TurnStatus } | null;
}

export function useChat() {
  const [chat, setChat] = useState<ChatState>({
    messages: [],
    loaded: false,
    failed: false,
    older: null,
    state: IDLE,
    thread: null,
    threads: [],
    proposals: [],
    mode: 'connecting',
    ended: null,
  });
  const seq = useRef<number | null>(null);
  const [attempt, setAttempt] = useState(0);
  const toast = useToast();

  const add = useCallback((incoming: ChatMessage[]) => {
    setChat((current) => {
      const messages = merge(current.messages, incoming);
      seq.current = lastSeq(messages);
      return { ...current, messages };
    });
  }, []);

  const refreshThreads = useCallback(async () => {
    const [answer, waiting] = await Promise.all([getChat(hub), listProposals(hub)]);
    setChat((current) => ({
      ...current,
      thread: answer.thread,
      threads: answer.threads,
      state: { working: answer.thread.working, turn: answer.thread.turn, since: answer.thread.since, progress: answer.thread.progress },
      proposals: waiting.proposals,
    }));
  }, []);

  const onEvent = useCallback(
    (event: ChatEvent) => {
      switch (event.event) {
        case 'message':
        case 'message_changed':
          add([event.data]);
          break;
        case 'state':
          setChat((current) => ({ ...current, state: event.data }));
          break;
        case 'proposals':
          if (event.data.thread === 'lineup') setChat((current) => ({ ...current, proposals: event.data.proposals }));
          else
            // What waits in another chat changed: its count above the thread follows.
            setChat((current) => ({
              ...current,
              threads: current.threads.map((t) => (t.id === event.data.thread ? { ...t, pending: event.data.proposals.length } : t)),
            }));
          break;
        case 'turn':
          if (['done', 'failed', 'cancelled'].includes(event.data.status)) {
            setChat((current) => ({ ...current, ended: { turn: event.data.id, status: event.data.status } }));
            void refreshThreads().catch(() => undefined);
          }
          break;
      }
    },
    [add, refreshThreads],
  );

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    const wait = (ms: number) =>
      new Promise<void>((resolve) => {
        const id = window.setTimeout(resolve, ms);
        signal.addEventListener('abort', () => {
          window.clearTimeout(id);
          resolve();
        });
      });

    async function poll() {
      while (!signal.aborted) {
        try {
          // The latest page, not only what came after: a card and a reaction change in place.
          const answer = await listMessages(hub, { limit: 100 });
          if (signal.aborted) return;
          add(answer.messages);
          await refreshThreads();
        } catch {
          // Tried again on the next round.
        }
        await wait(chatTiming.pollMs);
      }
    }

    /** What changed in place while no stream was open: the stream only replays new messages. */
    async function catchUp() {
      if (signal.aborted) return;
      const page = await listMessages(hub, { limit: 50 }).catch(() => null);
      if (page && !signal.aborted) add(page.messages);
    }

    async function run() {
      try {
        const [answer] = await Promise.all([listMessages(hub, { limit: 50 }), refreshThreads()]);
        if (signal.aborted) return;
        setChat((current) => {
          const messages = merge(current.messages, answer.messages);
          seq.current = lastSeq(messages);
          return { ...current, messages, older: answer.before, loaded: true, failed: false };
        });
      } catch {
        if (!signal.aborted) setChat((current) => ({ ...current, failed: true, loaded: true }));
        return;
      }
      let failures = 0;
      let delay = chatTiming.retryMs;
      while (!signal.aborted) {
        try {
          setChat((current) => (current.mode === 'live' ? current : { ...current, mode: 'live' }));
          await readChatStream({ getToken: () => tokenStore.token(), after: seq.current, signal, onEvent });
          failures = 0;
          delay = chatTiming.retryMs;
          // The server closes it every few minutes: opened again, never in a tight loop.
          await wait(chatTiming.retryMs);
          await catchUp();
        } catch {
          if (signal.aborted) return;
          failures += 1;
          if (failures >= chatTiming.failuresBeforePolling) {
            setChat((current) => ({ ...current, mode: 'polling' }));
            await poll();
            return;
          }
          await wait(delay);
          await catchUp();
          delay = Math.min(delay * 2, chatTiming.maxRetryMs);
        }
      }
    }

    void run();
    return () => controller.abort();
  }, [add, onEvent, refreshThreads, attempt]);

  const loadOlder = useCallback(async () => {
    if (chat.older === null) return;
    const answer = await listMessages(hub, { before: chat.older, limit: 50 });
    setChat((current) => ({ ...current, messages: merge(current.messages, answer.messages), older: answer.before }));
  }, [chat.older]);

  const send = useCallback(
    async (text: string, files: Upload[] = [], replyTo?: string, context?: ScreenContext) => {
      const answer = await sendMessage(hub, { text, files, reply_to: replyTo, context });
      add([answer.message]);
      setChat((current) => ({ ...current, state: { ...current.state, working: true, turn: answer.turn.id } }));
      return answer;
    },
    [add],
  );

  const stop = useCallback(async () => {
    const turn = chat.state.turn;
    if (turn) await cancelTurn(hub, turn);
  }, [chat.state.turn]);

  const decideOn = useCallback(
    async (decision: Decision, items: Chosen[], thread = 'lineup') => {
      try {
        const { outcome } = await decide(hub, decision, items, thread);
        if (outcome.message) add([outcome.message]);
        return outcome;
      } finally {
        void refreshThreads().catch(() => undefined);
      }
    },
    [add, refreshThreads],
  );

  /**
   * The choice shows as answered at once (DESIGN §4.5); a refusal or a failed request puts it
   * back with the rollback toast. The thread is this hook's own state, not a query's, so the
   * steps of `useOptimistic` are written here.
   */
  const answer = useCallback(
    async (choiceId: string, selected: string[]) => {
      let question = '';
      const mark = (answered: string[] | null) =>
        setChat((current) => ({
          ...current,
          messages: current.messages.map((message) => {
            if (message.choice?.id !== choiceId) return message;
            question = message.choice.question;
            return { ...message, choice: { ...message.choice, answered } };
          }),
        }));
      mark(selected);
      try {
        await answerChoice(hub, choiceId, selected);
      } catch (error) {
        mark(null);
        toast.show({ text: rollbackLine(question, error) });
      }
    },
    [toast],
  );

  /** Shown at once, as an answered choice is; taken back with the same toast. */
  const react = useCallback(
    async (message: ChatMessage, emoji: string | null) => {
      const put = (reaction: string | null) =>
        setChat((current) => ({
          ...current,
          messages: current.messages.map((m) => (m.id === message.id ? { ...m, reaction } : m)),
        }));
      put(emoji);
      try {
        const answer = await reactTo(hub, message.id, emoji);
        add([answer.message]);
      } catch (error) {
        put(message.reaction ?? null);
        toast.show({ text: rollbackLine(chatCopy.reaction.title, error) });
      }
    },
    [add, toast],
  );

  const retry = useCallback(() => {
    setChat((current) => ({ ...current, failed: false, loaded: false }));
    setAttempt((n) => n + 1);
  }, []);

  return { ...chat, loadOlder, send, stop, decide: decideOn, answer, react, retry, refreshThreads };
}
