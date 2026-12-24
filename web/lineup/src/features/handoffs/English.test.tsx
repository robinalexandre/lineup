import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const PLAIN = '2026-11-25-payments-review';
const IMPORTER = '2026-11-26-fix-the-importer';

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
    'GET /hub/v1/handoffs': { body: fixtures.handoffs },
    ...routes,
  });
  return renderApp(path);
}

async function openNote(id: string) {
  open(`/handoff/${id}`);
  const title = fixtures.handoffs.handoffs.find((h) => h.id === id)!.title;
  await screen.findByRole('heading', { level: 2, name: title });
}

const main = () => document.querySelector('main')!;
const data = () => dataStrings(fixtures.handoffs, fixtures.overview);
const stateCard = () => document.querySelector('.state-card') as HTMLElement;

describe('Handoffs in English', () => {
  it('lists what waits for you, what is open, and the closed ones', async () => {
    open('/handoff');
    const forYou = await screen.findByRole('region', { name: /Needs you/ });
    expect(within(forYou).getByRole('link', { name: /Fix the statement importer/ })).toHaveTextContent('Waiting for your answer');
    expect(within(forYou).getByRole('link', { name: /Fix the statement importer/ })).toHaveTextContent('To approve on windows');
    const opened = screen.getByRole('region', { name: /^Open/ });
    expect(within(opened).getByRole('link', { name: /Idées pour le salon/ })).toHaveTextContent('from the iPhone');
    await userEvent.click(screen.getByRole('button', { name: /Closed/ }));
    expect(screen.getByRole('link', { name: /Essai du nouveau cache/ })).toHaveTextContent('Cancelled');
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('says when there is no note', async () => {
    open('/handoff', { 'GET /hub/v1/handoffs': { body: fixtures.handoffsEmpty } });
    expect(await screen.findByText('No handoffs.')).toBeInTheDocument();
    expect(frenchLeft(main(), dataStrings(fixtures.handoffsEmpty, fixtures.overview))).toEqual([]);
  });

  it('shows a plain note with its chips, state and actions', async () => {
    await openNote(PLAIN);
    const article = screen.getByRole('article');
    expect(article).toHaveTextContent('From windows');
    expect(within(article).getByLabelText('Repo contoso/shop-api')).toBeInTheDocument();
    expect(stateCard()).toHaveTextContent('To pick up, written on windows');
    expect(within(stateCard()).getByRole('button', { name: 'Send to Sam' })).toBeInTheDocument();
    expect(within(article).getByRole('button', { name: 'Edit' })).toBeInTheDocument();
    expect(frenchLeft(main(), data())).toEqual([]);

    await userEvent.click(screen.getByRole('button', { name: 'More' }));
    expect(screen.getByRole('menuitem', { name: 'Copy the pick-up command' })).toBeInTheDocument();
    expect(frenchLeft(screen.getByRole('menu'), data())).toEqual([]);
  });

  it('shows a run waiting for an answer, its report and the reply composer', async () => {
    await openNote(IMPORTER);
    const article = screen.getByRole('article');
    expect(stateCard()).toHaveTextContent('Approve this on windows first');
    expect(stateCard()).toHaveTextContent('Lineup only runs notes you approved on that computer.');
    expect(within(article).getByRole('region', { name: 'Report from windows' })).toBeInTheDocument();
    expect(screen.getByRole('textbox', { name: 'Answer for windows' })).toHaveAttribute('placeholder', 'Answer…');
    expect(screen.getByRole('button', { name: 'Add to the note' })).toHaveAttribute('title', 'Add to the note (Ctrl ↩)');
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('shows the editor of a plain note', async () => {
    await openNote(PLAIN);
    await userEvent.click(screen.getByRole('button', { name: 'Edit' }));
    const editor = screen.getByRole('form', { name: 'Edit handoff' });
    expect(within(editor).getByRole('button', { name: 'Monospaced font' })).toBeInTheDocument();
    expect(frenchLeft(editor, data())).toEqual([]);
  });

  it('shows the new handoff dialog and its checks', async () => {
    open('/handoff');
    await screen.findByRole('region', { name: /Needs you/ });
    await userEvent.click(screen.getByRole('button', { name: 'New' }));
    await userEvent.click(screen.getByRole('menuitem', { name: /handoff/i }));
    const dialog = screen.getByRole('dialog', { name: 'New handoff' });
    expect(dialog).toHaveTextContent('Written from the app, not signed: it never runs by itself.');
    await userEvent.type(within(dialog).getByLabelText('Repo'), 'shop-api');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Create handoff' }));
    expect(within(dialog).getByText('A title is needed.')).toBeInTheDocument();
    expect(within(dialog).getByText('Write the repo as owner/name.')).toBeInTheDocument();
    expect(frenchLeft(dialog, data(), ['shop-api'])).toEqual([]);

    await userEvent.click(within(dialog).getByRole('button', { name: 'Cancel' }));
    const discard = screen.getByRole('alertdialog', { name: 'Discard your changes?' });
    expect(frenchLeft(discard)).toEqual([]);
  });
});
