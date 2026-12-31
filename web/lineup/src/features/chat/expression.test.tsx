import { act, fireEvent, render, renderHook, screen } from '@testing-library/react';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ChatMessage } from '../../api/chat';
import { aboutStore, readAbout } from '../../shared/assistant';
import type { Activity } from './activity';
import { AssistantAvatar } from './AssistantCard';
import { expressionOf, REPLY_HOLD_MS, useFaceExpression } from './expression';
import { DEFAULT_PLACE, facePlace, FloatingFace, ShowFaceButton } from './FloatingFace';
import { message } from './testing';

vi.mock('../../api/images', () => ({ useHubImage: (path: string | null) => ({ url: path ? `blob:${path}` : null, failed: false }) }));

const FACE = `${'a'.repeat(64)}.jpg`;
const SMILE = `${'b'.repeat(64)}.jpg`;
const FOCUSED = `${'c'.repeat(64)}.jpg`;
const about = (more: object = {}) => ({ assistant_name: 'Sam', languages: ['fr', 'en'], ...more });
const withLooks = () => aboutStore.set(about({ assistant_face: FACE, assistant_expressions: { smile: SMILE, focused: FOCUSED } }));

afterEach(() => {
  vi.useRealTimers();
  aboutStore.set(about());
  facePlace.clear();
});

describe('the expression of the face', () => {
  it('follows what the assistant does first, then what it gave its reply, then rests', () => {
    expect(expressionOf('idle', null)).toBe('neutral');
    expect(expressionOf('listening', 'amused')).toBe('caring');
    expect(expressionOf('thinking', 'amused')).toBe('focused');
    expect(expressionOf('acting', null)).toBe('focused');
    expect(expressionOf('replied', 'amused')).toBe('amused');
    expect(expressionOf('idle', 'surprised')).toBe('surprised');
    expect(expressionOf('done', null)).toBe('smile');
    expect(expressionOf('failed', null)).toBe('caring');
  });

  it('takes a reply’s expression as it arrives, for a moment, and never from the history', () => {
    vi.useFakeTimers();
    const chat = (messages: ChatMessage[], loaded = true) => ({ loaded, messages });
    const old = message(1, { expression: 'amused' });
    const { result, rerender } = renderHook(({ now, activity }: { now: ReturnType<typeof chat>; activity: Activity }) => useFaceExpression(now, activity), {
      initialProps: { now: chat([old]), activity: 'idle' as Activity },
    });
    expect(result.current).toBe('neutral');
    rerender({ now: chat([old, message(2, { role: 'user', expression: 'smile' })]), activity: 'thinking' });
    expect(result.current).toBe('focused');
    rerender({ now: chat([old, message(2, { role: 'user' }), message(3, { expression: 'smile' })]), activity: 'replied' });
    expect(result.current).toBe('smile');
    rerender({ now: chat([old, message(2, { role: 'user' }), message(3, { expression: 'smile' })]), activity: 'idle' });
    expect(result.current).toBe('smile');
    act(() => void vi.advanceTimersByTime(REPLY_HOLD_MS + 1));
    expect(result.current).toBe('neutral');
    // A reply that says nothing of its face leaves it as it is.
    rerender({ now: chat([old, message(4)]), activity: 'idle' });
    expect(result.current).toBe('neutral');
  });

  it('draws the look the chosen face has, and the face itself for one it has not', () => {
    withLooks();
    const { container, rerender } = render(<AssistantAvatar size={96} expression="smile" />);
    const avatar = () => container.querySelector('.assistant-avatar')!;
    const shown = () => [...container.querySelectorAll('.assistant-avatar__look[data-shown]')].map((look) => look.getAttribute('src'));
    expect(avatar()).toHaveAttribute('data-expression', 'smile');
    expect(container.querySelectorAll('.assistant-avatar__look')).toHaveLength(2);
    expect(shown()).toEqual([`blob:/assistant/faces/${SMILE}`]);
    rerender(<AssistantAvatar size={96} expression="focused" />);
    expect(shown()).toEqual([`blob:/assistant/faces/${FOCUSED}`]);
    // No picture for this one, or a name a later server invented: the face as it is.
    for (const name of ['neutral', 'surprised', 'radiant']) {
      rerender(<AssistantAvatar size={96} expression={name} />);
      expect(avatar()).not.toHaveAttribute('data-expression');
      expect(shown()).toEqual([]);
    }
  });

  it('keeps the one picture for a face without expressions, a preview and the initial', () => {
    aboutStore.set(about({ assistant_face: FACE }));
    const plain = render(<AssistantAvatar expression="smile" />);
    expect(plain.container.querySelectorAll('img')).toHaveLength(1);
    plain.unmount();
    withLooks();
    const preview = render(<AssistantAvatar image={`/assistant/faces/${SMILE}`} expression="smile" />);
    expect(preview.container.querySelectorAll('img')).toHaveLength(1);
    preview.unmount();
    const still = render(<AssistantAvatar />);
    expect(still.container.querySelectorAll('img')).toHaveLength(1);
    still.unmount();
    aboutStore.set(about());
    const initial = render(<AssistantAvatar expression="smile" />);
    expect(initial.container.querySelector('.assistant-avatar__disc')).toHaveTextContent('S');
    expect(initial.container.querySelector('img')).toBeNull();
  });

  it('reads the expressions of /about only with a face, and drops what is not a picture’s name', () => {
    const read = readAbout(about({ assistant_face: FACE, assistant_expressions: { smile: SMILE, amused: '../x.jpg', later: 3 } }));
    expect(read?.assistant_expressions).toEqual({ smile: SMILE });
    expect(readAbout(about({ assistant_expressions: { smile: SMILE } }))?.assistant_expressions).toBeUndefined();
    expect(readAbout(about({ assistant_face: FACE, assistant_expressions: 'all' }))?.assistant_expressions).toBeUndefined();
    expect(readAbout(about({ assistant_face: FACE }))).toEqual(about({ assistant_face: FACE }));
  });
});

describe('the floating portrait', () => {
  beforeEach(() => facePlace.clear());

  const stage = () =>
    render(
      <div>
        <ShowFaceButton />
        <FloatingFace activity="idle" expression="smile" />
      </div>,
    );

  it('is not there without a face: the initial stays in the title', () => {
    stage();
    expect(screen.queryByTestId('floating-face')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Afficher le portrait' })).toBeNull();
  });

  it('shows the face larger with its expression, hides on its button and comes back from the title', () => {
    withLooks();
    stage();
    const portrait = screen.getByTestId('floating-face');
    expect(portrait.querySelector('.assistant-avatar')).toHaveAttribute('data-expression', 'smile');
    expect(screen.queryByRole('button', { name: 'Afficher le portrait' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Masquer le portrait' }));
    expect(screen.queryByTestId('floating-face')).toBeNull();
    expect(facePlace.get().hidden).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Afficher le portrait' }));
    expect(screen.getByTestId('floating-face')).toBeInTheDocument();
    expect(facePlace.get()).toEqual(DEFAULT_PLACE);
  });

  it('is dragged within its room and kept where it was left, on this device', () => {
    withLooks();
    stage();
    const root = screen.getByTestId('floating-face');
    const parent = root.parentElement!;
    Object.defineProperty(root, 'offsetParent', { get: () => parent });
    Object.defineProperty(root, 'offsetWidth', { get: () => 100 });
    Object.defineProperty(root, 'offsetHeight', { get: () => 100 });
    Object.defineProperty(parent, 'clientWidth', { get: () => 500 });
    Object.defineProperty(parent, 'clientHeight', { get: () => 900 });
    const handle = screen.getByRole('button', { name: /Déplacer le portrait/ });
    // A press that does not move is not a drag.
    fireEvent.pointerDown(handle, { button: 0, clientX: 400, clientY: 50 });
    fireEvent.pointerMove(handle, { clientX: 402, clientY: 51 });
    fireEvent.pointerUp(handle);
    expect(facePlace.get()).toEqual(DEFAULT_PLACE);

    fireEvent.pointerDown(handle, { button: 0, clientX: 400, clientY: 50 });
    fireEvent.pointerMove(handle, { clientX: 200, clientY: 450 });
    expect(root).toHaveAttribute('data-dragging');
    fireEvent.pointerUp(handle);
    expect(root).not.toHaveAttribute('data-dragging');
    expect(facePlace.get()).toEqual({ x: 0.5, y: 0.5, hidden: false });
    expect(root.style.getPropertyValue('--face-x')).toBe('0.5');
    // Never out of its room, however far the pointer goes.
    fireEvent.pointerDown(handle, { button: 0, clientX: 200, clientY: 450 });
    fireEvent.pointerMove(handle, { clientX: -4000, clientY: 9000 });
    fireEvent.pointerUp(handle);
    expect(facePlace.get()).toEqual({ x: 0, y: 1, hidden: false });
  });

  it('moves with the arrow keys, for who does not drag', () => {
    withLooks();
    stage();
    const handle = screen.getByRole('button', { name: /Déplacer le portrait/ });
    fireEvent.keyDown(handle, { key: 'ArrowLeft' });
    fireEvent.keyDown(handle, { key: 'ArrowDown' });
    expect(facePlace.get().x).toBeCloseTo(0.95);
    expect(facePlace.get().y).toBeCloseTo(0.05);
    fireEvent.keyDown(handle, { key: 'ArrowUp' });
    fireEvent.keyDown(handle, { key: 'ArrowUp' });
    expect(facePlace.get().y).toBe(0);
  });

  it('falls back to its corner when what was kept is not a place', () => {
    window.localStorage.setItem('lineup.chat.face.v1', JSON.stringify({ x: 'left', y: 7, hidden: 'yes' }));
    expect(facePlace.get()).toEqual({ x: 1, y: 1, hidden: false });
    window.localStorage.setItem('lineup.chat.face.v1', '"nowhere"');
    expect(facePlace.get()).toEqual(DEFAULT_PLACE);
  });

  const css = readFileSync(join(process.cwd(), 'src', 'features', 'chat', 'chat.css'), 'utf8');

  it('takes the pointer on the portrait and its button only, and stays over the thread', () => {
    expect(css).toMatch(/\.floating-face \{[^}]*pointer-events: none;/);
    expect(css).toMatch(/\.floating-face__portrait \{[^}]*pointer-events: auto;/);
    expect(css).toMatch(/\.chat__stage \{[^}]*position: relative;/);
  });

  it('changes expression and place at once under “Reduce motion”', () => {
    const block = css.slice(css.indexOf('“Reduce motion”: an expression changes at once'));
    expect(block.slice(0, 260)).toMatch(/@media \(prefers-reduced-motion: reduce\) \{\s+\.assistant-avatar__look,\s+\.floating-face,\s+\.floating-face__hide \{\s+transition: none;/);
  });
});
