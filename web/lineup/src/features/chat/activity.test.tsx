import { act, render, renderHook, screen, waitFor } from '@testing-library/react';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ChatMessage, TurnStatus } from '../../api/chat';
import { aboutStore } from '../../shared/assistant';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { activityOf, arrival, MOMENT_MS, useAssistantActivity, type Activity } from './activity';
import { AssistantAvatar } from './AssistantCard';
import { item, message } from './testing';

vi.mock('../../api/images', () => ({ useHubImage: (path: string | null) => ({ url: path ? 'blob:face' : null, failed: false }) }));

interface Chat {
  loaded: boolean;
  messages: ChatMessage[];
  state: { working: boolean; progress: string | null };
  ended: { turn: string; status: TurnStatus } | null;
}

const chat = (more: Partial<Chat> = {}): Chat => ({
  loaded: true,
  messages: [message(1)],
  state: { working: false, progress: null },
  ended: null,
  ...more,
});

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  vi.useRealTimers();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

describe('what the assistant is doing', () => {
  it('reads listening, thinking and acting from what the chat knows, and rests otherwise', () => {
    const still = { recording: false, working: false, progress: null, moment: null };
    expect(activityOf(still)).toBe('idle');
    expect(activityOf({ ...still, working: true })).toBe('thinking');
    expect(activityOf({ ...still, working: true, progress: 'Lit le calendrier' })).toBe('acting');
    expect(activityOf({ ...still, moment: 'done' })).toBe('done');
    // What lasts wins over a moment, and the user's own voice over the rest.
    expect(activityOf({ ...still, working: true, moment: 'replied' })).toBe('thinking');
    expect(activityOf({ recording: true, working: true, progress: 'x', moment: 'failed' })).toBe('listening');
  });

  it('shows a reply, an action done or failed once, and nothing for a step, a notice or the user', () => {
    expect(arrival(message(2))).toBe('replied');
    expect(arrival(message(2, { kind: 'voice' }))).toBe('replied');
    expect(arrival(message(2, { kind: 'result', items: [item(1, 'none', 'done')] }))).toBe('done');
    expect(arrival(message(2, { kind: 'result', items: [item(1, 'none', 'done'), item(2, 'none', 'failed')] }))).toBe('failed');
    expect(arrival(message(2, { kind: 'progress' }))).toBeNull();
    expect(arrival(message(2, { kind: 'notice' }))).toBeNull();
    expect(arrival(message(2, { role: 'user' }))).toBeNull();
  });

  it('is still for the history as it loads, then shows a reply for a moment and rests again', () => {
    const { result, rerender } = renderHook(({ now }: { now: Chat }) => useAssistantActivity(now, false), {
      initialProps: { now: chat({ loaded: false, messages: [] }) },
    });
    rerender({ now: chat() });
    expect(result.current).toBe('idle');
    rerender({ now: chat({ messages: [message(1), message(2, { role: 'user' })], state: { working: true, progress: null } }) });
    expect(result.current).toBe('thinking');
    rerender({ now: chat({ messages: [message(1), message(2, { role: 'user' })], state: { working: true, progress: 'Cherche' } }) });
    expect(result.current).toBe('acting');
    rerender({ now: chat({ messages: [message(1), message(2, { role: 'user' }), message(3)] }) });
    expect(result.current).toBe('replied');
    act(() => void vi.advanceTimersByTime(MOMENT_MS.replied));
    expect(result.current).toBe('idle');
    // Older messages loaded above are no arrival.
    rerender({ now: chat({ messages: [message(0), message(1), message(2, { role: 'user' }), message(3)] }) });
    expect(result.current).toBe('idle');
  });

  it('shows a failed turn once, and nothing for one the user stopped', () => {
    const { result, rerender } = renderHook(({ now }: { now: Chat }) => useAssistantActivity(now, false), { initialProps: { now: chat() } });
    rerender({ now: chat({ messages: [message(1), message(2, { kind: 'notice' })], ended: { turn: 't_1', status: 'cancelled' } }) });
    expect(result.current).toBe('idle');
    rerender({ now: chat({ messages: [message(1), message(2, { kind: 'notice' }), message(3, { kind: 'notice' })], ended: { turn: 't_2', status: 'failed' } }) });
    expect(result.current).toBe('failed');
    act(() => void vi.advanceTimersByTime(MOMENT_MS.failed));
    expect(result.current).toBe('idle');
  });

  it('listens while a voice message is recorded', () => {
    const { result, rerender } = renderHook(({ recording }: { recording: boolean }) => useAssistantActivity(chat(), recording), {
      initialProps: { recording: false },
    });
    rerender({ recording: true });
    expect(result.current).toBe('listening');
    rerender({ recording: false });
    expect(result.current).toBe('idle');
  });

  it('leaves no timer behind', () => {
    const { rerender, unmount } = renderHook(({ now }: { now: Chat }) => useAssistantActivity(now, false), { initialProps: { now: chat() } });
    rerender({ now: chat({ messages: [message(1), message(2)] }) });
    expect(vi.getTimerCount()).toBe(1);
    unmount();
    expect(vi.getTimerCount()).toBe(0);
  });
});

describe('the chat’s title', () => {
  it('moves the face while the assistant works on the thread the app already reads', async () => {
    vi.useRealTimers();
    signIn();
    const thread = { id: 'lineup', label: 'Lineup', pending: 0, voice: false, working: true, turn: 't_1', since: '2026-12-07T09:00:00Z', progress: 'Lit le calendrier' };
    mockFetch({
      'GET /hub/v1/chat': { body: { thread, threads: [thread] } },
      'GET /hub/v1/chat/messages': { body: { messages: [message(1)], before: null } },
      'GET /hub/v1/chat/proposals': { body: { proposals: [] } },
    });
    renderApp('/chat');
    const title = await screen.findByTestId('assistant-card-title');
    await waitFor(() => expect(title.querySelector('.assistant-avatar')).toHaveAttribute('data-activity', 'acting'));
    vi.unstubAllGlobals();
  });
});

describe('the face that moves', () => {
  const face = (activity: Activity | undefined, image: string | null) => {
    const { container } = render(<AssistantAvatar size={26} image={image} {...(activity ? { activity } : {})} />);
    return container.querySelector('.assistant-avatar')!;
  };

  it('marks the same element for a picture and for the initial, and nothing at rest', () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
    const initial = face('thinking', null);
    expect(initial).toHaveAttribute('data-activity', 'thinking');
    expect(initial.querySelector('.assistant-avatar__disc')).toHaveTextContent('S');
    const picture = face('thinking', '/assistant/faces/a.jpg');
    expect(picture).toHaveAttribute('data-activity', 'thinking');
    expect(picture.querySelector('.assistant-avatar__disc img')).toHaveAttribute('src', 'blob:face');
    expect(face('idle', null)).not.toHaveAttribute('data-activity');
    expect(face(undefined, null)).not.toHaveAttribute('data-activity');
  });

  const css = readFileSync(join(process.cwd(), 'src', 'features', 'chat', 'chat.css'), 'utf8');
  const frames = [...css.matchAll(/@keyframes (face-[a-z]+) \{([\s\S]*?)\n\}/g)];

  it('animates only transform and opacity, so nothing is laid out or painted again', () => {
    expect(frames.map((frame) => frame[1]).sort()).toEqual(['face-breathe', 'face-listen', 'face-nod', 'face-settle', 'face-shake', 'face-turn']);
    for (const [, name, body] of frames) {
      const properties = [...body!.matchAll(/^\s+([a-z-]+):/gm)].map((found) => found[1]);
      expect(properties.length, name).toBeGreaterThan(0);
      expect(properties.filter((property) => property !== 'transform' && property !== 'opacity'), name).toEqual([]);
    }
  });

  it('runs nothing at rest, plays a moment once, and stops for “Reduce motion”', () => {
    const rules = [...css.matchAll(/\.assistant-avatar[^{]*\{[^}]*animation: (face-[^;]+);/g)].map((found) => found[0]);
    expect(rules.length).toBe(7);
    expect(rules.every((rule) => rule.includes('[data-activity='))).toBe(true);
    const once = rules.filter((rule) => /'(replied|done|failed)'/.test(rule));
    expect(once.length).toBe(4);
    expect(once.every((rule) => / 1;$/.test(rule))).toBe(true);
    const reduced = css.slice(css.indexOf('@keyframes face-shake'));
    const block = reduced.slice(reduced.indexOf('@media (prefers-reduced-motion: reduce)'));
    expect(block.slice(0, 260)).toMatch(/\.assistant-avatar\[data-activity\]::after,\s+\.assistant-avatar\[data-activity\] \.assistant-avatar__disc \{\s+animation: none;/);
  });
});
