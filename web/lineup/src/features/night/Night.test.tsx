import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/portrait': { body: fixtures.portrait },
    'GET /hub/v1/dreams': { body: fixtures.dreams },
    'GET /hub/v1/autonomy': { body: fixtures.autonomy },
    'GET /hub/v1/reminders': { body: fixtures.reminders },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) =>
  calls.filter((call) => call.method !== 'GET').map((call) => [call.method, call.path, call.body]);
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const row = (id: string) => document.querySelector(`[data-testid="${id}"]`) as HTMLElement;
const section = (name: string | RegExp) => screen.getByRole('region', { name }) as HTMLElement;

beforeEach(() => {
  window.localStorage.setItem('lineup.sidebar.assistant', 'open');
});

describe('Portrait', () => {
  it('says what Sam knows of you: a portrait to read, the adopted one, what is kept, the habits', async () => {
    open('/portrait');
    expect(await screen.findByRole('heading', { level: 1, name: 'Portrait' })).toBeInTheDocument();
    expect(screen.getByText(/^Ce que Sam sait de toi aujourd’hui\./)).toBeInTheDocument();
    await screen.findByText('Nouveau portrait à relire');
    const waiting = section('Nouveau portrait à relire');
    expect(waiting.textContent).toContain('Tu cuisines plus le soir');
    expect(waiting.textContent).toContain('Ce qui compte pour toi en ce moment');
    expect(waiting.textContent).toContain('Écrit cette nuit, d’après tes derniers échanges.');
    expect(section('Ton portrait').textContent).toContain('Adopté le 19 novembre');
    expect(row('line-f_5e0b2d7c9a1f').textContent).toContain('Retenu le 20 novembre · jusqu’au 30 novembre');
    const habits = section('Tes habitudes');
    expect(habits.textContent).toContain('Vu juste 13 fois sur 20 ces 14 derniers jours');
    expect(habits.textContent).toContain('Très probable');
    expect(habits.textContent).not.toMatch(/\d\s?%/);
    expect(within(habits).getAllByText('C’est arrivé')).toHaveLength(2);
    expect(within(habits).getByText('Pas arrivé')).toBeInTheDocument();
    expect(within(habits).getAllByText('Hier')).toHaveLength(2);
  });

  it('elides before an assistant whose name starts with a vowel', async () => {
    aboutStore.set({ assistant_name: 'Alma', languages: ['fr'] });
    open('/portrait');
    expect(await screen.findByText(/^Ce qu’Alma sait de toi aujourd’hui\./)).toBeInTheDocument();
  });

  it('leaves what a night learned to Rêves and the standing approvals to Autorisations', async () => {
    open('/portrait');
    await screen.findByText('Nouveau portrait à relire');
    expect(screen.queryByText('Fait les courses le samedi matin')).toBeNull();
    const link = screen.getByRole('link', { name: '1 chose apprise la nuit, à retenir si tu veux' });
    expect(link).toHaveAttribute('href', '/lineup/dreams');
    expect(screen.queryByRole('region', { name: /sans demander/ })).toBeNull();
  });

  it('adopts the waiting portrait with a line dropped and one reworded', async () => {
    const { calls } = open('/portrait', {
      'POST /hub/v1/portrait/adopt': { body: { ...clone(fixtures.portrait), portrait: { ...fixtures.portrait.portrait!, waiting: null } } },
    });
    await screen.findByText('Nouveau portrait à relire');
    await userEvent.click(within(row('line-p_b2c3d4e5f6a1')).getByRole('button', { name: 'Écarter' }));
    expect(row('line-p_b2c3d4e5f6a1')).toHaveClass('night__line--dropped');
    await userEvent.click(within(row('line-p_c3d4e5f6a1b2')).getByRole('button', { name: 'Reformuler' }));
    const dialog = screen.getByRole('dialog', { name: 'Reformuler' });
    const box = within(dialog).getByRole('textbox');
    await userEvent.clear(box);
    await userEvent.type(box, 'Courir deux fois par semaine');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await userEvent.click(screen.getByRole('button', { name: 'Adopter 4 lignes sur 5' }));
    await waitFor(() => expect(toastText()).toContain('Portrait adopté'));
    expect(writes(calls)).toEqual([
      [
        'POST',
        '/hub/v1/portrait/adopt',
        { rev: '1b9e0c4d2a8f7e63', drop: ['p_b2c3d4e5f6a1'], edits: { p_c3d4e5f6a1b2: 'Courir deux fois par semaine' } },
      ],
    ]);
    expect(screen.queryByText('Nouveau portrait à relire')).toBeNull();
  });

  it('reads again when the portrait changed elsewhere', async () => {
    const { calls } = open('/portrait', {
      'POST /hub/v1/portrait/adopt': { status: 412, body: { ...fixtures.errorChangedElsewhere, current: {} } },
    });
    await screen.findByText('Nouveau portrait à relire');
    await userEvent.click(screen.getByRole('button', { name: 'Adopter' }));
    await waitFor(() => expect(toastText()).toContain('Ça a changé entre-temps'));
    await waitFor(() => expect(calls.filter((call) => call.path === '/hub/v1/portrait')).toHaveLength(2));
  });

  it('refuses the waiting portrait after asking', async () => {
    const { calls } = open('/portrait', { 'POST /hub/v1/portrait/drop': { body: fixtures.portrait } });
    await screen.findByText('Nouveau portrait à relire');
    await userEvent.click(screen.getByRole('button', { name: 'Refuser' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Refuser' }));
    await waitFor(() => expect(writes(calls)).toEqual([['POST', '/hub/v1/portrait/drop', { rev: '1b9e0c4d2a8f7e63' }]]));
  });

  it('rewords and forgets a fact of the memory, and a line of the adopted portrait', async () => {
    const { calls } = open('/portrait', {
      'PATCH /hub/v1/portrait/facts/f_2b1c0e9d4a7f': { body: fixtures.portrait },
      'DELETE /hub/v1/portrait/facts/f_8d3a6c1e0b9f': { body: fixtures.portrait },
      'DELETE /hub/v1/portrait/items/p_2c9e4a1b7d0f': { body: fixtures.portrait },
    });
    await screen.findByText('A un chat nommé Miso');
    await userEvent.click(within(row('line-f_2b1c0e9d4a7f')).getByRole('button', { name: 'Reformuler' }));
    const box = within(screen.getByRole('dialog')).getByRole('textbox');
    await userEvent.clear(box);
    await userEvent.type(box, 'A deux chats');
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(toastText()).toContain('Phrase reformulée'));

    await userEvent.click(within(row('line-f_8d3a6c1e0b9f')).getByRole('button', { name: 'Oublier' }));
    await userEvent.click(within(screen.getByRole('alertdialog', { name: /Oublier cette phrase/ })).getByRole('button', { name: 'Oublier' }));
    await userEvent.click(within(row('line-p_2c9e4a1b7d0f')).getByRole('button', { name: 'Oublier' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Oublier' }));
    await waitFor(() =>
      expect(writes(calls)).toEqual([
        ['PATCH', '/hub/v1/portrait/facts/f_2b1c0e9d4a7f', { text: 'A deux chats' }],
        ['DELETE', '/hub/v1/portrait/facts/f_8d3a6c1e0b9f', undefined],
        ['DELETE', '/hub/v1/portrait/items/p_2c9e4a1b7d0f', undefined],
      ]),
    );
  });

  it('puts what waits for an answer first: the portrait to read, then what the nights learned', async () => {
    open('/portrait');
    await screen.findByText('Nouveau portrait à relire');
    const order = [...document.querySelectorAll('.form-section')].map((node) => node.textContent ?? '');
    expect(order[0]).toContain('Nouveau portrait à relire');
    expect(order[1]).toContain('1 chose apprise la nuit, à retenir si tu veux');
    expect(order.findIndex((text) => text.startsWith('Ton portrait'))).toBeGreaterThan(1);
  });

  it('shows the five newest facts, then Tout voir opens them all with the same actions', async () => {
    const answer = clone(fixtures.portrait);
    answer.memory!.facts = Array.from({ length: 23 }, (_, n) => ({
      id: `f_${String(n).padStart(12, '0')}`,
      text: n === 3 ? 'Joue du piano le mardi' : `Fait numéro ${n}`,
      since: `2026-11-${String(n + 1).padStart(2, '0')}`,
      until: null,
    }));
    answer.guesses!.recent = Array.from({ length: 8 }, (_, n) => ({ day: '2026-11-25', what: `Devine ${n}`, confidence: 0.5, came_true: true }));
    const { calls } = open('/portrait', {
      'GET /hub/v1/portrait': { body: answer },
      'DELETE /hub/v1/portrait/facts/f_000000000003': { body: answer },
    });
    const kept = await screen.findByRole('region', { name: 'Retenu sur toi' });
    const rows = kept.querySelectorAll('[data-testid^="line-f_"]');
    expect([...rows].map((row) => row.textContent)).toEqual(
      expect.arrayContaining([expect.stringContaining('Fait numéro 22'), expect.stringContaining('Fait numéro 18')]),
    );
    expect(rows).toHaveLength(5);
    expect(within(section('Tes habitudes')).getAllByText(/^Devine /)).toHaveLength(5);
    expect(within(section('Tes habitudes')).getByRole('link', { name: 'Tout voir (8)' })).toHaveAttribute('href', '/lineup/portrait/guesses');

    await userEvent.click(within(kept).getByRole('link', { name: 'Tout voir (23)' }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Retenu sur toi' })).toBeInTheDocument();
    expect(document.querySelector('.settings__back')).toHaveAttribute('href', '/lineup/portrait');
    await screen.findByText('Fait numéro 22');
    expect(document.querySelectorAll('[data-testid^="line-f_"]')).toHaveLength(23);
    await userEvent.type(screen.getByRole('searchbox', { name: 'Chercher dans ce qui est retenu' }), 'piano');
    expect(document.querySelectorAll('[data-testid^="line-f_"]')).toHaveLength(1);
    await userEvent.click(within(row('line-f_000000000003')).getByRole('button', { name: 'Oublier' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Oublier' }));
    await waitFor(() => expect(writes(calls)).toEqual([['DELETE', '/hub/v1/portrait/facts/f_000000000003', undefined]]));
  });

  it('shows every guess checked on a screen of its own', async () => {
    const answer = clone(fixtures.portrait);
    answer.guesses!.recent = Array.from({ length: 8 }, (_, n) => ({ day: '2026-11-25', what: `Devine ${n}`, confidence: 0.5, came_true: false }));
    open('/portrait/guesses', { 'GET /hub/v1/portrait': { body: answer } });
    expect(await screen.findByRole('heading', { level: 1, name: 'Vérifié les jours d’avant' })).toBeInTheDocument();
    expect(await screen.findAllByText(/^Devine /)).toHaveLength(8);
  });

  it('says when what is kept cannot be read, and hides what the hub does not serve', async () => {
    const answer = clone(fixtures.portrait);
    answer.memory = { facts: [], unavailable: true };
    answer.guesses = null;
    answer.portrait = null;
    answer.to_keep = [];
    open('/portrait', { 'GET /hub/v1/portrait': { body: answer } });
    expect(await screen.findByText('Ce qui est retenu n’a pas pu être lu pour l’instant. Réessaie dans un moment.')).toBeInTheDocument();
    expect(screen.queryByText('Tes habitudes')).toBeNull();
    expect(screen.queryByText('Ton portrait')).toBeNull();
  });
});

describe('Rêves', () => {
  it('shows each night under its name in words, with what it left and what to do with it', async () => {
    open('/dreams');
    expect(await screen.findByRole('heading', { level: 1, name: 'Rêves' })).toBeInTheDocument();
    expect(screen.getByText(/^Ce à quoi Sam a repensé pendant la nuit/)).toBeInTheDocument();
    const last = await screen.findByRole('article', { name: 'Cette nuit' });
    expect(section('Cette nuit')).toContainElement(last);
    expect(last.textContent).toContain('recettes au potiron');
    expect(last.textContent).toContain('Raconté aujourd’hui à 08:02');
    expect(within(last).getByText('Te proposer une soupe de saison chaque dimanche ?')).toBeInTheDocument();
    expect(within(row('fact-k_1a9c3e5b7d0f')).getByText('Retenu')).toBeInTheDocument();
    expect(last.textContent).toContain('Une idée pour toi');
    expect(within(section('Nuit de lundi à mardi')).getByRole('article', { name: 'Nuit de lundi à mardi' })).toBeInTheDocument();
    const ideaOnly = within(section('Nuit de samedi à dimanche')).getByRole('article', { name: 'Nuit de samedi à dimanche' });
    expect(ideaOnly.textContent).toContain('Tu ne l’as pas reprise dans la journée.');
    expect(within(ideaOnly).getByRole('button', { name: 'Noté pas utile' })).toHaveAttribute('aria-pressed', 'true');
  });

  it('says what each answer does, and that none is needed', async () => {
    open('/dreams');
    const last = await screen.findByRole('article', { name: 'Cette nuit' });
    expect(screen.getAllByText('Tu peux ne rien répondre.', { exact: false })).toHaveLength(1);
    expect(within(within(last).getByRole('group', { name: 'Le rêve' })).getByRole('button', { name: 'Utile' })).toBeInTheDocument();
    expect(within(within(last).getByRole('group', { name: 'Le rêve' })).getByRole('button', { name: 'Pas utile' })).toBeInTheDocument();
    expect(within(last).getAllByText('Sert seulement à orienter ses prochaines nuits.')).toHaveLength(2);
    expect(within(row('fact-k_7d0a3c9b1e2f')).getByRole('button', { name: 'Pas besoin' })).toBeInTheDocument();
    expect(within(last).getByText('Sam s’en souviendra à chaque demande.')).toBeInTheDocument();
    expect(document.body.textContent).not.toMatch(/Garder|Écarter|Gardé|Écarté/);
  });

  it('names the assistant that will remember, elided where French says so', async () => {
    aboutStore.set({ assistant_name: 'Alma', languages: ['fr'] });
    open('/dreams');
    const last = await screen.findByRole('article', { name: 'Cette nuit' });
    expect(within(last).getByText('Alma s’en souviendra à chaque demande.')).toBeInTheDocument();
  });

  it('keeps a fact a night learned only on the user’s tap', async () => {
    const { calls } = open('/dreams', {
      'POST /hub/v1/dreams/2026-11-25/facts/k_7d0a3c9b1e2f': { body: { night: fixtures.dreams.nights[0] } },
    });
    await screen.findByRole('article', { name: 'Cette nuit' });
    await userEvent.click(within(row('fact-k_7d0a3c9b1e2f')).getByRole('button', { name: 'Retenir' }));
    await waitFor(() =>
      expect(writes(calls)).toEqual([['POST', '/hub/v1/dreams/2026-11-25/facts/k_7d0a3c9b1e2f', { answer: 'kept' }]]),
    );
  });

  it('marks a dream useful, leaves a fact out and marks an idea useful', async () => {
    const night = clone(fixtures.dreams.nights[0]!);
    const { calls } = open('/dreams', {
      'POST /hub/v1/dreams/2026-11-25/answer': { body: { night: { ...night, answer: 'kept' } } },
      'POST /hub/v1/dreams/2026-11-25/facts/k_7d0a3c9b1e2f': {
        body: { night: { ...night, answer: 'kept', facts: [{ ...night.facts[0]!, answer: 'dropped' }, night.facts[1]!] } },
      },
      'POST /hub/v1/dreams/2026-11-25/idea': { body: { night: { ...night, idea: { ...night.idea!, answer: 'kept' } } } },
    });
    const last = await screen.findByRole('article', { name: 'Cette nuit' });
    await userEvent.click(within(within(last).getByRole('group', { name: 'Le rêve' })).getByRole('button', { name: 'Utile' }));
    await waitFor(() => expect(toastText()).toContain('Rêve noté utile'));
    await userEvent.click(within(row('fact-k_7d0a3c9b1e2f')).getByRole('button', { name: 'Pas besoin' }));
    await waitFor(() => expect(within(row('fact-k_7d0a3c9b1e2f')).getByText('Pas retenu')).toBeInTheDocument());
    await userEvent.click(within(within(last).getByRole('group', { name: 'Une idée pour toi' })).getByRole('button', { name: 'Utile' }));
    await waitFor(() => expect(toastText()).toContain('Idée notée utile'));
    expect(writes(calls)).toEqual([
      ['POST', '/hub/v1/dreams/2026-11-25/answer', { answer: 'kept' }],
      ['POST', '/hub/v1/dreams/2026-11-25/facts/k_7d0a3c9b1e2f', { answer: 'dropped' }],
      ['POST', '/hub/v1/dreams/2026-11-25/idea', { answer: 'kept' }],
    ]);
  });

  it('turns a proposal into a reminder with the reminder form, prefilled', async () => {
    open('/dreams');
    const last = await screen.findByRole('article', { name: 'Cette nuit' });
    await userEvent.click(within(last).getAllByRole('button', { name: 'En faire un rappel' })[0]!);
    const dialog = await screen.findByRole('dialog');
    expect(within(dialog).getByDisplayValue('Te proposer une soupe de saison chaque dimanche ?')).toBeInTheDocument();
  });

  it('offers no reminder while the hub serves none', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['dreams', 'portrait'] });
    open('/dreams');
    await screen.findByRole('article', { name: 'Cette nuit' });
    expect(screen.queryByRole('button', { name: 'En faire un rappel' })).toBeNull();
  });

  it('says when no night left anything', async () => {
    open('/dreams', { 'GET /hub/v1/dreams': { body: { today: '2026-11-26', last_night: null, nights: [], ideas: false } } });
    expect(await screen.findByText(/^Pas encore de rêve\. Chaque nuit, Sam repense à ta journée/)).toBeInTheDocument();
  });

  it('says when last night left nothing, above the nights before', async () => {
    const answer = clone(fixtures.dreams);
    answer.last_night = null;
    answer.nights = answer.nights.filter((night) => night.night !== '2026-11-25');
    open('/dreams', { 'GET /hub/v1/dreams': { body: answer } });
    expect(await screen.findByText('Rien cette nuit qui valait d’être raconté.')).toBeInTheDocument();
    expect(section('Cette nuit').textContent).toContain('Rien cette nuit');
  });
});

describe('the sidebar', () => {
  it('leads to Portrait and Rêves when the hub serves them, and hides them otherwise', async () => {
    open('/today');
    const nav = await screen.findByRole('complementary', { name: 'Barre latérale' });
    expect(within(nav).getByRole('link', { name: 'Portrait' })).toHaveAttribute('href', '/lineup/portrait');
    expect(within(nav).getByRole('link', { name: 'Rêves' })).toHaveAttribute('href', '/lineup/dreams');
  });

  it('hides them when /about leaves them out', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['reminders'] });
    open('/today');
    const nav = await screen.findByRole('complementary', { name: 'Barre latérale' });
    expect(within(nav).queryByRole('link', { name: 'Portrait' })).toBeNull();
    expect(within(nav).queryByRole('link', { name: 'Rêves' })).toBeNull();
  });
});
