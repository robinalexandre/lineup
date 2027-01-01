/**
 * The assistant's face, larger, floating over the chat: dragged anywhere over the thread
 * (never over the title or the composer), hidden with its button and brought back from the
 * chat's title. Where it sits and whether it is hidden are kept on this device. Only the
 * portrait itself takes the pointer: what is around and under its corners stays clickable.
 * Outside the chat (the shell puts it over every screen) a press opens the chat over the
 * page; a drag is never a press.
 */

import { useEffect, useRef, useState, type KeyboardEvent, type PointerEvent as ReactPointerEvent } from 'react';
import { Icon } from '../../design/Icon';
import { useAssistantFacePath } from '../../shared/assistant';
import { localValue } from '../../shared/localValue';
import type { Activity } from './activity';
import { AssistantAvatar } from './AssistantCard';
import { chatCopy } from './copy';

/** Where the portrait sits, as shares of the room it may move in (0, 0: top left), and whether it is hidden. */
export interface FacePlace {
  x: number;
  y: number;
  hidden: boolean;
}

const share = (value: unknown, fallback: number) => (typeof value === 'number' && Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : fallback);

export const DEFAULT_PLACE: FacePlace = { x: 1, y: 0, hidden: false };

export const facePlace = localValue<FacePlace>('lineup.chat.face.v1', DEFAULT_PLACE, (raw) => {
  const kept = raw as Partial<FacePlace> | null;
  if (!kept || typeof kept !== 'object') return null;
  return { x: share(kept.x, DEFAULT_PLACE.x), y: share(kept.y, DEFAULT_PLACE.y), hidden: kept.hidden === true };
});

/** A pointer that moved less than this pressed the portrait, it did not drag it. */
const DRAG_PX = 4;
const KEY_STEP = 0.05;

export function FloatingFace({ activity, expression, onOpen }: { activity: Activity; expression: string; onOpen?: () => void }) {
  const face = useAssistantFacePath();
  const place = facePlace.use();
  const root = useRef<HTMLDivElement>(null);
  const drag = useRef<{ x: number; y: number; startX: number; startY: number; moved: boolean } | null>(null);
  const [live, setLive] = useState<{ x: number; y: number } | null>(null);
  /** The press that ends a drag: it moved the portrait, it opens nothing. */
  const dragged = useRef(false);
  const copy = chatCopy.face;

  useEffect(() => () => void (drag.current = null), []);

  if (!face || place.hidden) return null;
  const at = live ?? place;

  /** The room the portrait may move in: its positioned parent, less the portrait itself. */
  const room = () => {
    const node = root.current;
    const parent = node?.offsetParent as HTMLElement | null;
    if (!node || !parent) return null;
    return { width: Math.max(1, parent.clientWidth - node.offsetWidth), height: Math.max(1, parent.clientHeight - node.offsetHeight) };
  };

  const onPointerDown = (event: ReactPointerEvent<HTMLButtonElement>) => {
    if (event.button !== 0) return;
    event.currentTarget.setPointerCapture?.(event.pointerId);
    dragged.current = false;
    drag.current = { x: at.x, y: at.y, startX: event.clientX, startY: event.clientY, moved: false };
  };
  const onPointerMove = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const from = drag.current;
    if (!from) return;
    const dx = event.clientX - from.startX;
    const dy = event.clientY - from.startY;
    if (!from.moved && Math.hypot(dx, dy) < DRAG_PX) return;
    from.moved = true;
    const space = room();
    if (!space) return;
    setLive({ x: share(from.x + dx / space.width, from.x), y: share(from.y + dy / space.height, from.y) });
  };
  const onPointerUp = () => {
    const from = drag.current;
    drag.current = null;
    dragged.current = Boolean(from?.moved);
    if (from?.moved && live) facePlace.set((kept) => ({ ...kept, ...live }));
    setLive(null);
  };
  const onClick = () => {
    const moved = dragged.current;
    dragged.current = false;
    if (!moved) onOpen?.();
  };
  const onKeyDown = (event: KeyboardEvent<HTMLButtonElement>) => {
    const step: Record<string, [number, number]> = { ArrowLeft: [-KEY_STEP, 0], ArrowRight: [KEY_STEP, 0], ArrowUp: [0, -KEY_STEP], ArrowDown: [0, KEY_STEP] };
    const by = step[event.key];
    if (!by) return;
    event.preventDefault();
    facePlace.set((kept) => ({ ...kept, x: share(kept.x + by[0], kept.x), y: share(kept.y + by[1], kept.y) }));
  };

  return (
    <div
      ref={root}
      className="floating-face"
      data-testid="floating-face"
      data-dragging={live ? '' : undefined}
      style={{ '--face-x': at.x, '--face-y': at.y } as React.CSSProperties}
    >
      <button
        type="button"
        className="floating-face__portrait"
        aria-label={onOpen ? copy.open : copy.move}
        title={onOpen ? copy.open : copy.move}
        aria-haspopup={onOpen ? 'dialog' : undefined}
        onClick={onClick}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerUp}
        onPointerCancel={onPointerUp}
        onKeyDown={onKeyDown}
      >
        <AssistantAvatar size="100%" activity={activity} expression={expression} />
      </button>
      <button type="button" className="floating-face__hide" aria-label={copy.hide} title={copy.hide} onClick={() => facePlace.set((kept) => ({ ...kept, hidden: true }))}>
        <Icon name="close" size={12} />
      </button>
    </div>
  );
}

/** In the toolbar of every screen while the portrait is hidden: brings it back where it was. */
export function ShowFaceButton() {
  const face = useAssistantFacePath();
  const place = facePlace.use();
  const copy = chatCopy.face;
  if (!face || !place.hidden) return null;
  return (
    <button type="button" className="button button--icon" aria-label={copy.show} title={copy.show} onClick={() => facePlace.set((kept) => ({ ...kept, hidden: false }))}>
      <Icon name="portrait" size={17} />
    </button>
  );
}
