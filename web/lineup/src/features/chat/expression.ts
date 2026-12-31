/**
 * The expression of the assistant's face (docs/hub-api.md §44): what it does comes first
 * (it listens, it thinks, it acts), then what it gave its last reply, for a moment, then its
 * plain face again. A face that has no picture for an expression shows the one it has.
 */

import { useEffect, useRef, useState } from 'react';
import type { ChatMessage } from '../../api/chat';
import { useAssistantMotions } from '../../shared/assistant';
import type { Activity } from './activity';

/** How long a reply's expression stays before the face rests. */
export const REPLY_HOLD_MS = 8000;
/** A wink is a moment: the face is back sooner. */
export const WINK_HOLD_MS = 1800;

const WHILE: Partial<Record<Activity, string>> = {
  listening: 'caring',
  thinking: 'focused',
  acting: 'focused',
  done: 'smile',
  failed: 'caring',
};

export function expressionOf(activity: Activity, said: string | null): string {
  if (activity === 'listening' || activity === 'thinking' || activity === 'acting') return WHILE[activity]!;
  return said ?? WHILE[activity] ?? 'neutral';
}

interface Watched {
  loaded: boolean;
  messages: ChatMessage[];
}

export function useFaceExpression(chat: Watched, activity: Activity): string {
  const [said, setSaid] = useState<string | null>(null);
  const timer = useRef<number | null>(null);
  const seen = useRef<string | null | undefined>(undefined);
  const last = chat.messages[chat.messages.length - 1];
  const motions = useAssistantMotions();

  useEffect(() => {
    if (!chat.loaded) return;
    const id = last?.id ?? null;
    // The history as it loads is not a reply said now.
    const fresh = seen.current !== undefined && id !== seen.current;
    seen.current = id;
    if (!fresh || last?.role !== 'assistant' || !last.expression) return;
    if (timer.current !== null) window.clearTimeout(timer.current);
    setSaid(last.expression);
    timer.current = window.setTimeout(
      () => {
        timer.current = null;
        setSaid(null);
      },
      motions[last.expression] === 'wink' ? WINK_HOLD_MS : REPLY_HOLD_MS,
    );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [chat.loaded, last?.id]);

  useEffect(
    () => () => {
      if (timer.current !== null) window.clearTimeout(timer.current);
    },
    [],
  );

  return expressionOf(activity, said);
}
