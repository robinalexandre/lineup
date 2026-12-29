/**
 * What the assistant is doing, for its face in the chat's title (chat.css, "The face moves"):
 * read from what the chat already knows (the recorder, the thread's `working` and `progress`,
 * the messages that arrive, how a turn ended), never asked of the server. At rest nothing
 * moves; a reply, an action done or a failure shows once, for a moment.
 */

import { useEffect, useRef, useState } from 'react';
import type { ChatMessage, TurnStatus } from '../../api/chat';

export type Moment = 'replied' | 'done' | 'failed';
export type Activity = 'idle' | 'listening' | 'thinking' | 'acting' | Moment;

/** How long a moment shows, a little over its animation in chat.css. */
export const MOMENT_MS: Record<Moment, number> = { replied: 700, done: 1100, failed: 900 };

/** What a message of the assistant shows once as it arrives; null for one that shows nothing. */
export function arrival(message: ChatMessage): Moment | null {
  if (message.role !== 'assistant') return null;
  if (message.kind === 'result') return message.items.some((item) => item.status === 'failed') ? 'failed' : 'done';
  // A step is told by `progress`; a notice follows a stop as well as a failure, which the turn tells apart.
  if (message.kind === 'progress' || message.kind === 'notice') return null;
  return 'replied';
}

export function activityOf(now: { recording: boolean; working: boolean; progress: string | null; moment: Moment | null }): Activity {
  if (now.recording) return 'listening';
  if (now.working) return now.progress ? 'acting' : 'thinking';
  return now.moment ?? 'idle';
}

interface Watched {
  loaded: boolean;
  messages: ChatMessage[];
  state: { working: boolean; progress: string | null };
  ended: { turn: string; status: TurnStatus } | null;
}

export function useAssistantActivity(chat: Watched, recording: boolean): Activity {
  const [moment, setMoment] = useState<Moment | null>(null);
  const timer = useRef<number | null>(null);
  const seen = useRef<string | null | undefined>(undefined);
  const last = chat.messages[chat.messages.length - 1];

  const show = (what: Moment) => {
    if (timer.current !== null) window.clearTimeout(timer.current);
    setMoment(what);
    timer.current = window.setTimeout(() => {
      timer.current = null;
      setMoment(null);
    }, MOMENT_MS[what]);
  };

  useEffect(() => {
    if (!chat.loaded) return;
    const id = last?.id ?? null;
    // The history as it loads is not an arrival.
    const first = seen.current === undefined;
    const fresh = !first && id !== seen.current;
    seen.current = id;
    const what = fresh && last ? arrival(last) : null;
    if (what) show(what);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [chat.loaded, last?.id]);

  useEffect(() => {
    if (chat.ended?.status === 'failed') show('failed');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [chat.ended?.turn, chat.ended?.status]);

  useEffect(
    () => () => {
      if (timer.current !== null) window.clearTimeout(timer.current);
    },
    [],
  );

  return activityOf({ recording, working: chat.state.working, progress: chat.state.progress, moment });
}
