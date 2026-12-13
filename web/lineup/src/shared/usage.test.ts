import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from './assistant';
import {
  flushUsage,
  resetUsage,
  setUsageSender,
  slug,
  trackAction,
  trackScreen,
  trackSlowLoad,
  type UsageEvent,
  type UsageSender,
} from './usage';

let sent: UsageEvent[][];
let sender: ReturnType<typeof vi.fn<UsageSender>>;

function start(status = 200) {
  sent = [];
  sender = vi.fn<UsageSender>(async (events) => {
    sent.push(events);
    return status;
  });
  resetUsage({ suspend: false });
  setUsageSender(sender);
}

beforeEach(() => {
  vi.useFakeTimers();
  start();
});

afterEach(() => {
  vi.useRealTimers();
});

describe('the usage tracker', () => {
  it('sends one batch 3 s after the first event', async () => {
    trackScreen('reminders');
    trackAction('sentinel_rule');
    trackSlowLoad('api.reminders', 2300);
    expect(sender).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(3000);
    expect(sender).toHaveBeenCalledTimes(1);
    expect(sent[0]!.map((e) => [e.kind, e.name])).toEqual([
      ['screen_opened', 'reminders'],
      ['action_used', 'sentinel_rule'],
      ['slow_load', 'api.reminders'],
    ]);
    expect(sent[0]![2]).toMatchObject({ ms: 2300 });
    expect(sent[0]![0]!.id).toMatch(/^[A-Za-z0-9-]{8,40}$/);
    expect(new Set(sent[0]!.map((e) => e.id)).size).toBe(3);
  });

  it('sends at once at 20 events', async () => {
    for (let i = 0; i < 20; i++) trackAction(`action_${i}`);
    await vi.advanceTimersByTimeAsync(0);
    expect(sender).toHaveBeenCalledTimes(1);
    expect(sent[0]).toHaveLength(20);
  });

  it('counts the same screen once in a row and ignores a quick load', async () => {
    trackScreen('sessions');
    trackScreen('sessions');
    trackSlowLoad('api.dev', 400);
    await flushUsage();
    expect(sent[0]).toHaveLength(1);
  });

  it('sends nothing unless the server lists usage_analytics', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    trackScreen('reminders');
    trackAction('x_done');
    await vi.advanceTimersByTimeAsync(5000);
    expect(sender).not.toHaveBeenCalled();
    aboutStore.set({ ...aboutStore.get(), features: ['reminders', 'usage_analytics'] });
    trackScreen('today');
    await flushUsage();
    expect(sent[0]!.map((e) => e.name)).toEqual(['today']);
  });

  it('drops a name that is not a slug, so no text can leave', async () => {
    for (const text of ['Hello World', 'sam@example.com', 'Rappel « Pain »', 'https://example.com/a', '123', '', 'a'.repeat(41), 'Sessions']) {
      expect(slug(text)).toBeNull();
      trackScreen(text);
      trackAction(text);
      trackSlowLoad(text, 5000);
    }
    expect(slug('mail-send')).toBe('mail_send');
    await flushUsage();
    expect(sender).not.toHaveBeenCalled();
  });

  it('never retries a failed post', async () => {
    sender.mockRejectedValueOnce(new Error('offline'));
    trackScreen('today');
    await vi.advanceTimersByTimeAsync(3000);
    await vi.advanceTimersByTimeAsync(60_000);
    expect(sender).toHaveBeenCalledTimes(1);
  });

  it('turns off on a 404 until the feature was unlisted and is listed again', async () => {
    start(404);
    trackScreen('today');
    await flushUsage();
    expect(sender).toHaveBeenCalledTimes(1);
    trackScreen('meals');
    trackAction('more_done');
    await flushUsage();
    expect(sender).toHaveBeenCalledTimes(1);
    // The server no longer lists it, then lists it again.
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    trackScreen('timers');
    aboutStore.set({ ...aboutStore.get(), features: ['reminders', 'usage_analytics'] });
    trackScreen('chat');
    await flushUsage();
    expect(sender).toHaveBeenCalledTimes(2);
    expect(sent[1]!.map((e) => e.name)).toEqual(['chat']);
  });

  it('sends nothing without a sender (signed out)', async () => {
    setUsageSender(null);
    trackScreen('today');
    await flushUsage();
    expect(sender).not.toHaveBeenCalled();
  });
});
