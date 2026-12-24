import { act, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { timers, timersStore, type KitchenTimer } from '../../shared/timers';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { durationText, clockText } from './timersModel';

const NOW = new Date('2026-11-26T14:35:00Z').getTime();
const NBSP = ' ';
const NNBSP = ' ';

const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';

class FakeAudioContext {
  static made = 0;
  state = 'running';
  currentTime = 0;
  destination = {};
  constructor() {
    FakeAudioContext.made += 1;
  }
  resume() {
    return Promise.resolve();
  }
  createOscillator() {
    oscillators.push(1);
    return { type: '', frequency: { value: 0 }, connect: (next: unknown) => next, start: () => undefined, stop: () => undefined };
  }
  createGain() {
    return {
      gain: { setValueAtTime: () => undefined, exponentialRampToValueAtTime: () => undefined },
      connect: (next: unknown) => next,
    };
  }
}
let oscillators: number[] = [];
const spoken: string[] = [];
const notifications: { title: string; options: NotificationOptions }[] = [];
const requestPermission = vi.fn(async () => {
  FakeNotification.permission = 'granted';
  return 'granted' as NotificationPermission;
});
class FakeNotification {
  static permission: NotificationPermission = 'default';
  static requestPermission = requestPermission;
  onclick: (() => void) | null = null;
  constructor(title: string, options: NotificationOptions) {
    notifications.push({ title, options });
  }
  close() {}
}

beforeEach(() => {
  vi.useFakeTimers({ shouldAdvanceTime: true, toFake: ['Date', 'setInterval', 'clearInterval', 'setTimeout', 'clearTimeout'] });
  vi.setSystemTime(NOW);
  oscillators = [];
  spoken.length = 0;
  notifications.length = 0;
  FakeNotification.permission = 'default';
  requestPermission.mockClear();
  vi.stubGlobal('AudioContext', FakeAudioContext);
  vi.stubGlobal('Notification', FakeNotification);
  vi.stubGlobal('SpeechSynthesisUtterance', class {
    lang = '';
    rate = 1;
    constructor(public text: string) {}
  });
  vi.stubGlobal('speechSynthesis', { speak: (utterance: { text: string }) => spoken.push(utterance.text) });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function timer(partial: Partial<KitchenTimer> & { key: string; label: string }): KitchenTimer {
  return { guide: null, guideId: null, total: 300, end: NOW + 300_000, remaining: null, done: false, created: NOW, ...partial };
}

function open(path = '/timers') {
  signIn();
  mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
  const user = userEvent.setup({ advanceTimers: vi.advanceTimersByTime });
  return { ...renderApp(path), user };
}

/** The row of a timer by its label, no-break spaces kept (getByText folds them). */
function row(label: string): HTMLElement {
  const found = [...document.querySelectorAll('.timer-row__label')].find((node) => node.textContent === label);
  if (!found) throw new Error(`No timer row "${label}"`);
  return found.closest('li')!;
}

describe('timer texts', () => {
  it('writes durations and clocks as the native app', () => {
    expect(durationText(45)).toBe(`45${NBSP}s`);
    expect(durationText(90)).toBe(`1${NBSP}min${NBSP}30`);
    expect(durationText(300)).toBe(`5${NBSP}min`);
    expect(durationText(3900)).toBe(`1${NBSP}h${NBSP}05`);
    expect(clockText(245_000)).toBe('4:05');
    expect(clockText(3_725_000)).toBe('1:02:05');
    expect(clockText(100)).toBe('0:01');
  });
});

describe('Minuteurs', () => {
  it('says when there is none and starts a free one from a common duration', async () => {
    const { user } = open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Minuteurs' })).toBeInTheDocument();
    expect(screen.getByText('Aucun minuteur en cours.')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: `Lancer le minuteur Minuteur libre, 3${NBSP}min` }));
    const started = row(`Minuteur 3${NBSP}min`);
    expect(started).toHaveTextContent('Minuteur libre');
    expect(started).toHaveTextContent('3:00');
    expect(timers.list()).toHaveLength(1);
    expect(timers.list()[0]!.key).toMatch(/^free:/);
    // The first start asks for notifications and wakes the audio, from the click.
    expect(requestPermission).toHaveBeenCalledTimes(1);
    expect(FakeAudioContext.made).toBeGreaterThan(0);

    await user.click(screen.getByRole('button', { name: `Lancer le minuteur Minuteur libre, 5${NBSP}min` }));
    expect(timers.list()).toHaveLength(2);
    expect(requestPermission).toHaveBeenCalledTimes(1);
  });

  it('creates a named timer with Nouveau minuteur', async () => {
    const { user } = open();
    await screen.findByRole('heading', { level: 1, name: 'Minuteurs' });
    await user.click(screen.getByRole('button', { name: 'Nouveau' }));
    await user.click(screen.getByRole('menuitem', { name: 'Minuteur' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouveau minuteur' });
    await user.click(within(dialog).getByRole('button', { name: `10${NBSP}min` }));
    expect(within(dialog).getByText('10:00')).toBeInTheDocument();
    await user.type(within(dialog).getByRole('textbox', { name: 'Nom' }), 'Œufs');
    await user.click(within(dialog).getByRole('button', { name: 'Lancer' }));
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(row('Œufs')).toHaveTextContent('10:00');
    expect(timers.list()[0]).toMatchObject({ label: 'Œufs', total: 600 });
  });

  it('pauses, resumes, adds a minute and cancels with an undo', async () => {
    timersStore.set([timer({ key: 'poulet-riz-brocoli:1', label: 'Riz', guide: 'Poulet, riz et brocoli', guideId: 'poulet-riz-brocoli', total: 660, end: NOW + 400_000 })]);
    const { user } = open();
    const riz = await screen.findByText('Riz', { selector: '.timer-row__label' });
    const line = riz.closest('li')!;
    expect(within(line).getByRole('link', { name: 'Poulet, riz et brocoli' })).toHaveAttribute('href', '/lineup/guide/poulet-riz-brocoli');
    expect(line).toHaveTextContent('6:40');

    await user.click(within(line).getByRole('button', { name: 'Pause' }));
    expect(timers.list()[0]!.end).toBeNull();
    expect(row('Riz')).toHaveTextContent('En pause');
    await act(() => vi.advanceTimersByTimeAsync(10_000));
    expect(row('Riz')).toHaveTextContent('6:40');

    await user.click(within(row('Riz')).getByRole('button', { name: 'Reprendre' }));
    expect(timers.list()[0]!.end).not.toBeNull();
    await user.click(within(row('Riz')).getByRole('button', { name: 'Ajouter une minute' }));
    expect(row('Riz')).toHaveTextContent('7:40');

    await user.click(within(row('Riz')).getByRole('button', { name: 'Annuler le minuteur' }));
    expect(timers.list()).toHaveLength(0);
    expect(toastText()).toContain('Minuteur annulé');
    await user.click(screen.getByRole('button', { name: 'Annuler' }));
    expect(timers.list()).toHaveLength(1);
  });

  it('rings when a timer ends: toast, tone, voice and notification, until stopped', async () => {
    FakeNotification.permission = 'granted';
    timersStore.set([
      timer({ key: 'free:a', label: 'Thé', total: 180, end: NOW + 2_000 }),
      timer({ key: 'free:b', label: 'Pâtes', total: 600, end: NOW + 500_000 }),
    ]);
    const { user } = open();
    await screen.findByText('Thé', { selector: '.timer-row__label' });
    expect(screen.queryByRole('heading', { name: /C’est l’heure/ })).toBeNull();

    await act(() => vi.advanceTimersByTimeAsync(2_500));
    expect(toastText()).toContain(`Thé${NNBSP}: c’est l’heure${NNBSP}!`);
    expect(spoken).toEqual(['Thé, c’est l’heure']);
    expect(notifications).toEqual([
      { title: 'Minuteurs', options: expect.objectContaining({ body: `Thé${NNBSP}: c’est l’heure${NNBSP}!`, tag: 'free:a', requireInteraction: true }) },
    ]);
    expect(screen.getByRole('heading', { name: /C’est l’heure/ })).toBeInTheDocument();
    expect(row('Thé')).toHaveClass('is-ringing');
    expect(row('Thé')).toHaveTextContent('Sonne');
    const tones = oscillators.length;
    expect(tones).toBe(3);
    await act(() => vi.advanceTimersByTimeAsync(2_500));
    expect(oscillators.length).toBe(6);

    await user.click(within(row('Thé')).getByRole('button', { name: 'Arrêter' }));
    expect(timers.list().map((t) => t.label)).toEqual(['Pâtes']);
    await act(() => vi.advanceTimersByTimeAsync(5_000));
    expect(oscillators.length).toBe(6);
  });

  it('catches up a timer that ended while the app was closed', async () => {
    timersStore.set([timer({ key: 'free:a', label: 'Thé', end: NOW - 60_000 })]);
    open('/today');
    await waitFor(() => expect(toastText()).toContain(`Thé${NNBSP}: c’est l’heure${NNBSP}!`));
    expect(timers.list()[0]!.done).toBe(true);
  });

  it('pauses the focused timer with Space and cancels it with Suppr', async () => {
    timersStore.set([timer({ key: 'free:a', label: 'Thé' })]);
    const { user } = open();
    await screen.findByText('Thé', { selector: '.timer-row__label' });
    row('Thé').focus();
    await user.keyboard(' ');
    expect(timers.list()[0]!.end).toBeNull();
    await user.keyboard(' ');
    expect(timers.list()[0]!.end).not.toBeNull();
    await user.keyboard('{Delete}');
    expect(timers.list()).toHaveLength(0);
  });

  it('says « … » tourne déjà for a step timer started twice', async () => {
    const { user } = open();
    await screen.findByRole('heading', { level: 1, name: 'Minuteurs' });
    timers.start({ key: 'g:1', label: 'Riz', total: 600 });
    const { startKitchenTimer } = await import('./startTimer');
    expect(startKitchenTimer({ key: 'g:1', label: 'Riz', total: 600 }).result).toBe('running');
    await user.keyboard('n');
    expect(screen.getByRole('dialog', { name: 'Nouveau minuteur' })).toBeInTheDocument();
  });
});
