/**
 * The chat opened over the page the user is on, from the floating face: a panel on a wide
 * window, a sheet on a phone. It is the chat itself (`ChatScreen`), with its thread and its
 * cards; the page under it keeps its scroll and what was being typed. Focus goes to the
 * composer, stays inside, and returns to the face on close; Escape closes it.
 */

import { useEffect, useRef, type KeyboardEvent } from 'react';
import type { AttachedScreen } from '../../shared/screenContext';
import { ChatScreen } from './ChatScreen';
import { chatCopy } from './copy';

const FOCUSABLE = 'input:not([disabled]), textarea:not([disabled]), select:not([disabled]), button:not([disabled]), a[href], [tabindex="0"]';

export function ChatPanel({ screen, onClose }: { screen: AttachedScreen | null; onClose: () => void }) {
  const panel = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    (panel.current?.querySelector<HTMLElement>('textarea:not([disabled])') ?? panel.current)?.focus();
    return () => previous?.focus?.();
  }, []);

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'Tab') return;
    const focusable = Array.from(panel.current?.querySelectorAll<HTMLElement>(FOCUSABLE) ?? []);
    const first = focusable[0];
    const last = focusable[focusable.length - 1];
    if (!first || !last) return;
    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault();
      first.focus();
    }
  };

  return (
    <div className="chat-panel__backdrop" data-testid="chat-panel-backdrop" onMouseDown={onClose}>
      <div
        ref={panel}
        className="chat-panel"
        role="dialog"
        aria-modal="true"
        aria-label={chatCopy.title}
        tabIndex={-1}
        onKeyDown={onKeyDown}
        onMouseDown={(event) => event.stopPropagation()}
      >
        <ChatScreen panel={{ screen, onClose }} />
      </div>
    </div>
  );
}
