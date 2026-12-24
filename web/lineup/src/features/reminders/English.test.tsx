import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // a Thursday, 15:35 in Paris

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/reminders': { body: fixtures.reminders },
    ...routes,
  });
  return renderApp(path);
}

const main = () => document.querySelector('main')!;
const data = () => dataStrings(fixtures.reminders, fixtures.overview);
const row = (title: string) => screen.getByRole('link', { name: new RegExp(title) }).closest('li')!;

describe('Reminders in English', () => {
  it('lists a space’s reminders by section, with the done ones unfolded', async () => {
    open('/reminder?space=perso');
    expect(await screen.findByRole('heading', { level: 1, name: 'Personal reminders' })).toBeInTheDocument();
    await screen.findAllByRole('checkbox');
    expect(screen.getByRole('region', { name: /Now/ })).toBeInTheDocument();
    expect(screen.getByRole('region', { name: /Upcoming/ })).toBeInTheDocument();
    expect(row('Arroser les plantes').textContent).toContain('every Monday and Thursday');
    expect(row('Prendre les vitamines').textContent).toContain('to do·every day·next: today');
    expect(screen.getByRole('textbox', { name: 'Add a reminder' })).toHaveAttribute('placeholder', 'Call the accountant tomorrow 9am…');
    await userEvent.click(screen.getByRole('button', { name: /^Done/ }));
    expect(screen.getByRole('link', { name: /Envoyer le dossier à la banque/ })).toHaveTextContent(/done on (24 Nov|Nov 24)/);
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('shows Work with its computer groups', async () => {
    open('/reminder?space=pro');
    expect(await screen.findByRole('heading', { level: 1, name: 'Work reminders' })).toBeInTheDocument();
    await screen.findAllByRole('checkbox');
    expect(screen.getByRole('heading', { level: 3, name: 'mac only' })).toBeInTheDocument();
    expect(row('Préparer le point').textContent).toContain('done today');
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('says when there is nothing', async () => {
    open('/reminder?space=pro', { 'GET /hub/v1/reminders': { body: fixtures.remindersEmpty } });
    expect(await screen.findByText('No reminders.')).toBeInTheDocument();
    expect(frenchLeft(main(), dataStrings(fixtures.remindersEmpty, fixtures.overview))).toEqual([]);
  });

  it('shows a reminder, then its snooze and stop dialogs', async () => {
    open('/reminder/2026-11-01-vitamines');
    const detail = (await screen.findByRole('heading', { level: 2, name: 'Prendre les vitamines' })).closest('article')!;
    expect(within(detail).getByRole('button', { name: 'Done for today' })).toBeInTheDocument();
    expect(within(detail).getByRole('region', { name: 'When' })).toHaveTextContent('Every day');
    expect(within(detail).getByRole('button', { name: 'Stop this reminder' })).toBeInTheDocument();
    expect(frenchLeft(main(), data())).toEqual([]);

    await userEvent.click(within(detail).getByRole('button', { name: 'Snooze' }));
    const snooze = screen.getByRole('dialog', { name: 'Snooze' });
    expect(within(snooze).getByRole('button', { name: /Next Monday/ })).toHaveTextContent(/Monday,? (30 November|November 30)/);
    expect(frenchLeft(snooze, data())).toEqual([]);
    await userEvent.click(within(snooze).getByRole('button', { name: 'Cancel' }));

    await userEvent.click(within(detail).getByRole('button', { name: 'Stop this reminder' }));
    const stop = screen.getByRole('alertdialog', { name: 'Stop this reminder for good?' });
    expect(frenchLeft(stop, data())).toEqual([]);
  });

  it('shows a reminder filed on a computer', async () => {
    open('/reminder/2026-11-02-point-equipe');
    const detail = (await screen.findByRole('heading', { level: 2, name: /Préparer le point/ })).closest('article')!;
    expect(detail).toHaveTextContent('Changed on a computer.');
    expect(within(detail).getByRole('button', { name: 'Move to Personal' })).toBeInTheDocument();
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('shows the new reminder form, its custom repetition and its checks', async () => {
    open('/reminder?space=perso');
    await screen.findAllByRole('checkbox');
    await userEvent.click(screen.getByRole('button', { name: 'New' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Reminder' }));
    const dialog = screen.getByRole('dialog', { name: 'New reminder' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(within(dialog).getByText('A title is needed.')).toBeInTheDocument();
    await userEvent.selectOptions(within(dialog).getByRole('combobox', { name: 'Repeat' }), 'custom');
    expect(within(dialog).getByRole('option', { name: 'Every Thursday' })).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: 'Thursday' })).toHaveTextContent('T');
    expect(within(dialog).getByRole('button', { name: 'Add a time' })).toBeInTheDocument();
    expect(frenchLeft(dialog, data())).toEqual([]);
  });
});
