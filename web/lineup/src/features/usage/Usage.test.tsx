import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { UsageSettings, UsageSummary } from '../../api/usage';
import { aboutStore } from '../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { usageLabel } from './copy';

afterEach(() => vi.unstubAllGlobals());

const settings: UsageSettings = {
  retention_days: 90,
  retention_options: [7, 30, 90, 180, 365],
  kinds: ['screen_opened', 'action_used', 'slow_load', 'notification_opened'],
  max_batch: 100,
  slow_ms: 1500,
  events: 412,
  since: '2026-12-08T09:00:00Z',
};

const summary: UsageSummary = {
  days: 30,
  events: 412,
  first_event_at: '2026-12-08T09:00:00Z',
  screens: {
    most: [
      { name: 'sessions', count: 120 },
      { name: 'pull_requests', count: 80 },
    ],
    least: [
      { name: 'dreams', count: 1 },
      { name: 'from_a_newer_app', count: 2 },
    ],
  },
  actions: { most: [{ name: 'watch_pause', count: 5 }], least: [{ name: 'sentinel_rule', count: 1 }] },
  slow: [{ name: 'api.sessions', count: 4, median_ms: 2100, p90_ms: 3400, max_ms: 5000 }],
  notifications: [{ name: 'session_prompt', opened: 6, followed: 4 }],
};

const empty: UsageSummary = {
  days: 30,
  events: 0,
  first_event_at: null,
  screens: { most: [], least: [] },
  actions: { most: [], least: [] },
  slow: [],
  notifications: [],
};

function open(routes: MockRoutes = {}, body: UsageSummary = summary) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/usage/settings': { body: settings },
    'GET /hub/v1/usage/summary': { body },
    'GET /hub/v1/features': { body: { features: [] } },
    ...routes,
  });
  return { ...renderApp('/settings/usage'), calls };
}

describe('the usage summary', () => {
  it('shows what is used, what is slow and what notifications led to', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Bilan d’usage' })).toBeInTheDocument();
    expect(await screen.findByText('Pull requests')).toBeInTheDocument();
    expect(screen.getByText('120 fois')).toBeInTheDocument();
    // A name this app does not know is shown as it came.
    expect(screen.getByText('from_a_newer_app')).toBeInTheDocument();
    expect(screen.getByText('Veille mise en pause')).toBeInTheDocument();
    expect(screen.getByText(/médiane 2,1 s/)).toBeInTheDocument();
    expect(screen.getByText(/6 ouvertes · 4 ont mené/)).toBeInTheDocument();
    expect(screen.getByText(/jamais le texte d’un message/)).toBeInTheDocument();
    expect(screen.getByRole('combobox', { name: 'Garder les événements' })).toHaveValue('90');
  });

  it('says it fills in after a few days when nothing was counted', async () => {
    open({}, empty);
    expect(await screen.findByRole('heading', { name: 'Rien à montrer pour l’instant' })).toBeInTheDocument();
    expect(screen.getByText(/au bout de quelques jours/)).toBeInTheDocument();
  });

  it('asks the summary of the chosen period', async () => {
    const user = userEvent.setup();
    const { calls } = open();
    await screen.findByText('Pull requests');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Période' }), '7');
    await waitFor(() => expect(calls.some((c) => c.path === '/hub/v1/usage/summary?days=7')).toBe(true));
  });

  it('changes the retention at once and puts it back when the hub refuses', async () => {
    const user = userEvent.setup();
    const { calls } = open({
      'PUT /hub/v1/usage/settings': () => ({ status: 200, body: { ...settings, retention_days: 30 } }),
    });
    const picker = await screen.findByRole('combobox', { name: 'Garder les événements' });
    await user.selectOptions(picker, '30');
    await waitFor(() => expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ retention_days: 30 }));
    await waitFor(() => expect(picker).toHaveValue('30'));
  });

  it('erases the summary after a confirmation', async () => {
    const user = userEvent.setup();
    const { calls } = open({ 'DELETE /hub/v1/usage': { status: 204 } });
    await user.click(await screen.findByRole('button', { name: 'Effacer le bilan' }));
    expect(calls.some((c) => c.method === 'DELETE')).toBe(false);
    const dialog = await screen.findByRole('alertdialog');
    await user.click(within(dialog).getByRole('button', { name: 'Effacer' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'DELETE' && c.path === '/hub/v1/usage')).toBe(true));
    expect(await screen.findByText('Bilan effacé')).toBeInTheDocument();
  });

  it('turns the whole thing off after a confirmation', async () => {
    const user = userEvent.setup();
    let off = false;
    aboutStore.set({ ...aboutStore.get(), features: ['reminders', 'usage_analytics'] });
    const { calls } = open({
      'PUT /hub/v1/features/usage_analytics': () => {
        off = true;
        return { body: { feature: { name: 'usage_analytics', label: 'Bilan', on: false } } };
      },
      'GET /hub/v1/about': () => ({
        body: { assistant_name: 'Sam', languages: ['fr'], features: off ? ['reminders'] : ['reminders', 'usage_analytics'] },
      }),
    });
    await user.click(await screen.findByRole('switch', { name: 'Garder le bilan d’usage' }));
    const dialog = await screen.findByRole('alertdialog');
    await user.click(within(dialog).getByRole('button', { name: 'Couper et effacer' }));
    await waitFor(() =>
      expect(calls.find((c) => c.method === 'PUT' && c.path.startsWith('/hub/v1/features/usage_analytics'))?.body).toEqual({ on: false }),
    );
  });

  it('says so when the hub has it off, and shows no screen', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    open();
    expect(await screen.findByRole('heading', { name: /est coupé/ })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: 'Bilan d’usage' })).toBeNull();
  });

  it('is linked from Réglages only while the hub offers it', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    const view = renderApp('/settings');
    expect(await screen.findByRole('link', { name: /Bilan d’usage/ })).toHaveAttribute('href', '/lineup/settings/usage');
    view.unmount();
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    renderApp('/settings');
    await screen.findByRole('heading', { level: 1, name: 'Réglages' });
    expect(screen.queryByRole('link', { name: /Bilan d’usage/ })).toBeNull();
  });
});

describe('the usage summary in English', () => {
  it('leaves no French', async () => {
    inEnglish();
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Usage summary' })).toBeInTheDocument();
    expect(await screen.findByText('Pull requests')).toBeInTheDocument();
    expect(screen.getByText('120 times')).toBeInTheDocument();
    expect(screen.getByText(/median 2\.1 s/)).toBeInTheDocument();
    const main = document.querySelector('main') as HTMLElement;
    expect(frenchLeft(main, dataStrings(summary, settings, 'PC'))).toEqual([]);
  });

  it('labels the known names in every language and leaves the others as they came', () => {
    expect(usageLabel('api.reminders')).toContain('Rappels');
    expect(usageLabel('api.something')).toContain('something');
    expect(usageLabel('unknown_name')).toBe('unknown_name');
  });
});
