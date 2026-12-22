import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Advice } from '../../api/meals';
import { undoWindow } from '../../shared/staging';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const NBSP = ' ';
const NNBSP = ' ';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  undoWindow.ms = 30;
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  undoWindow.ms = 5000;
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/meals': (_init, url) => {
      const date = url.searchParams.get('date');
      if (date === '2026-11-26') return { body: fixtures.meals };
      return { body: { ...clone(fixtures.mealsEmpty), date, days: fixtures.meals.days.filter((d) => d.date <= date!) } };
    },
    ...routes,
  });
  const view = renderApp(path);
  return { ...view, calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');
const card = (text: string) => screen.getByText(text).closest('article')!;
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';

async function loaded() {
  await screen.findByText('Skyr, flocons d’avoine, myrtilles'.replace('’', "'"));
}

describe('Journal alimentaire', () => {
  it('shows the day with its totals, its cards and the days before', async () => {
    open('/meals');
    expect(await screen.findByRole('heading', { level: 1, name: 'Aujourd’hui' })).toBeInTheDocument();
    await loaded();
    const totals = screen.getByRole('region', { name: 'Journal alimentaire' });
    expect(within(totals).getByRole('group', { name: /^Protéines/ })).toHaveAccessibleName(
      `Protéines, 65${NBSP}g, sous la cible (cible 100 à 125${NBSP}g)`,
    );
    expect(totals.textContent).toContain(`L 22${NBSP}g`);
    expect(totals.textContent).toContain(`G 150${NBSP}g`);
    expect(totals.textContent).toContain(`100 à 125${NBSP}g`);
    expect(totals).toHaveTextContent('Sam a estimé 2 repas sur 3.');

    const lunch = card('Poulet, riz basmati, brocoli');
    expect(lunch).toHaveTextContent('Déjeuner');
    expect(lunch).toHaveTextContent('12:40');
    expect(lunch).toHaveTextContent('Estimation de Sam');
    expect(lunch).toHaveTextContent('38g prot790kcal');
    expect(within(lunch).getByRole('button', { name: 'Photo du repas' })).toBeInTheDocument();
    expect(card("Pomme et une poignée d'amandes")).toHaveTextContent('Estimation indisponible');

    const previous = screen.getByRole('region', { name: 'Jours précédents' });
    expect(within(previous).getByRole('link', { name: /^Hier, 2 repas/ }).textContent).toContain(
      `2 repas · 70${NBSP}g prot · 820${NBSP}kcal`,
    );
    expect(within(previous).getByRole('link', { name: /^mar\. 24 nov\./ })).toBeInTheDocument();
  });

  it('draws no band for a target nobody set, and links to the profile once', async () => {
    open('/meals', { 'GET /hub/v1/meals': { body: { ...fixtures.meals, targets_set: ['protein_g'] } } });
    await loaded();
    const totals = screen.getByRole('region', { name: 'Journal alimentaire' });
    expect(within(totals).getByRole('group', { name: /^Protéines/ })).toHaveAccessibleName(/sous la cible/);
    const energy = within(totals).getByRole('group', { name: /^Énergie/ });
    expect(energy).not.toHaveAccessibleName(/cible/);
    expect(energy.querySelector('.gauge')).toBeNull();
    const links = screen.getAllByRole('link', { name: 'Fixer un objectif dans Mon profil' });
    expect(links).toHaveLength(1);
    expect(links[0]).toHaveAttribute('href', '/lineup/health/profile');
    const previous = screen.getByRole('region', { name: 'Jours précédents' });
    expect(within(previous).getByRole('link', { name: /^Hier, 2 repas/ })).not.toHaveAccessibleName(/Énergie/);
  });

  it('draws no band at all with no target set', async () => {
    open('/meals', { 'GET /hub/v1/meals': { body: { ...fixtures.meals, targets_set: [] } } });
    await loaded();
    expect(document.querySelectorAll('.gauge, .meals-bar__band')).toHaveLength(0);
    expect(screen.getAllByRole('link', { name: 'Fixer un objectif dans Mon profil' })).toHaveLength(1);
  });

  it('keeps every band, and no link, on a server without targets_set', async () => {
    open('/meals');
    await loaded();
    const totals = screen.getByRole('region', { name: 'Journal alimentaire' });
    expect(totals.querySelectorAll('.gauge')).toHaveLength(2);
    expect(screen.queryByRole('link', { name: 'Fixer un objectif dans Mon profil' })).toBeNull();
  });

  it('changes the day with the chevrons and the keys, never past today', async () => {
    const { router } = open('/meals');
    await loaded();
    expect(screen.getByRole('button', { name: 'Jour suivant' })).toBeDisabled();
    await userEvent.click(screen.getByRole('button', { name: 'Jour précédent' }));
    expect(router.state.location.pathname).toBe('/lineup/meals/2026-11-25');
    expect(await screen.findByRole('heading', { level: 1, name: 'Hier' })).toBeInTheDocument();
    expect(await screen.findByText('Rien de noté ce jour-là.')).toBeInTheDocument();
    await userEvent.keyboard('{ArrowLeft}');
    expect(await screen.findByRole('heading', { level: 1, name: 'Mardi 24 novembre' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Revenir à aujourd’hui' })).toBeInTheDocument();
    await userEvent.keyboard('{ArrowRight}{ArrowRight}');
    await waitFor(() => expect(router.state.location.pathname).toBe('/lineup/meals'));
    await userEvent.keyboard('{ArrowRight}');
    expect(router.state.location.pathname).toBe('/lineup/meals');
  });

  it('opens a previous day from its row', async () => {
    const { router } = open('/meals');
    await loaded();
    await userEvent.click(screen.getByRole('link', { name: /^lun\. 23 nov\./ }));
    expect(router.state.location.pathname).toBe('/lineup/meals/2026-11-23');
  });

  it('says what to do on an empty today', async () => {
    open('/meals', { 'GET /hub/v1/meals': { body: { ...fixtures.mealsEmpty, date: '2026-11-26' } } });
    expect((await screen.findByText(/^Une photo suffit/)).textContent).toBe(`Une photo suffit${NNBSP}: Sam s’occupe du reste.`);
    expect(screen.queryByRole('region', { name: 'Journal alimentaire' })).toBeNull();
    expect(screen.getByText('Rien sur les 30 jours d’avant.')).toBeInTheDocument();
  });

  it('shows an estimate under way, the person’s figures and a failed re-estimate', async () => {
    open('/meals', { 'GET /hub/v1/meals': { body: fixtures.mealsEstimating } });
    expect(await screen.findByText('Estimation en cours…')).toBeInTheDocument();
    expect(card("Pomme et une poignée d'amandes")).toHaveTextContent('Estimation en cours…');
  });

  it('keeps the figures of a failed re-estimate, with Réessayer', async () => {
    const { calls } = open('/meals', {
      'GET /hub/v1/meals': { body: fixtures.mealsEstimateFailed },
      'POST /hub/v1/meals/36246033f836/estimate': { status: 202, body: fixtures.mealEstimating },
    });
    await screen.findByText("Skyr, flocons d'avoine, myrtilles");
    expect(card("Skyr, flocons d'avoine, myrtilles")).toHaveTextContent('Ta correction');
    const lunch = card('Poulet, riz basmati, brocoli');
    expect(lunch.textContent).toContain(`La nouvelle estimation a échoué${NNBSP}: chiffres précédents.`);
    await userEvent.click(within(lunch).getByRole('button', { name: 'Réessayer' }));
    await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toEqual(['POST /hub/v1/meals/36246033f836/estimate']));
  });

  it('adds a meal without a photo', async () => {
    const { calls } = open('/meals', { 'POST /hub/v1/meals': { status: 201, body: fixtures.mealCreated } });
    await loaded();
    await userEvent.click(screen.getByRole('button', { name: 'Noter sans photo' }));
    const dialog = await screen.findByRole('dialog', { name: 'Nouveau repas' });
    expect(within(dialog).getByRole('radio', { name: 'Collation' })).toHaveAttribute('aria-checked', 'true');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(within(dialog).getByText('Une photo ou quelques mots, au moins.')).toBeInTheDocument();
    await userEvent.type(within(dialog).getByLabelText('Description du repas'), 'Yaourt et noix');
    await userEvent.click(within(dialog).getByRole('radio', { name: 'Apéro' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    const [post] = writes(calls);
    expect(post?.path).toBe('/hub/v1/meals');
    expect(post?.body).toEqual({
      date: '2026-11-26',
      time: '15:35',
      moment: 'aperitif',
      text: 'Yaourt et noix',
      photo: '',
      tz: 'Europe/Paris',
    });
    expect(post?.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('sends a picked photo as a data URL', async () => {
    const { calls } = open('/meals', { 'POST /hub/v1/meals': { status: 201, body: fixtures.mealCreated } });
    await loaded();
    await userEvent.click(within(document.querySelector<HTMLElement>('.meals-add')!).getByRole('button', { name: 'Photo du repas' }));
    const dialog = await screen.findByRole('dialog', { name: 'Nouveau repas' });
    const input = dialog.querySelector<HTMLInputElement>('input[type="file"]')!;
    await userEvent.upload(input, new File([new Uint8Array([0xff, 0xd8, 0xff])], 'repas.jpg', { type: 'image/jpeg' }));
    expect(await within(dialog).findByRole('img', { name: 'Photo du repas' })).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(String((writes(calls)[0]!.body as { photo: string }).photo)).toMatch(/^data:image\/jpeg;base64,/);
  });

  it('opens the sheet from ?new=text, then leaves the address', async () => {
    const { router } = open('/meals?new=text');
    expect(await screen.findByRole('dialog', { name: 'Nouveau repas' })).toBeInTheDocument();
    await waitFor(() => expect(router.state.location.search).toBe(''));
  });

  it('edits a meal without sending its photo again', async () => {
    const { calls } = open('/meals', {
      'PUT /hub/v1/meals/36246033f836': { body: { meal: { ...fixtures.meals.meals[1], text: 'Poulet, riz' } } },
    });
    await loaded();
    const lunch = card('Poulet, riz basmati, brocoli');
    await userEvent.click(within(lunch).getByRole('button', { name: 'Actions du repas' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Modifier' }));
    const dialog = await screen.findByRole('dialog', { name: 'Modifier le repas' });
    const text = within(dialog).getByLabelText('Description du repas');
    await userEvent.clear(text);
    await userEvent.type(text, 'Poulet, riz');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({
      method: 'PUT',
      path: '/hub/v1/meals/36246033f836',
      body: { date: '2026-11-26', time: '12:40', moment: 'lunch', text: 'Poulet, riz', tz: 'Europe/Paris' },
    });
    expect(writes(calls)[0]!.body).not.toHaveProperty('photo');
  });

  it('removes the photo of a meal with photo null', async () => {
    const { calls } = open('/meals', { 'PUT /hub/v1/meals/36246033f836': { body: { meal: { ...fixtures.meals.meals[1], photo: '' } } } });
    await loaded();
    await userEvent.click(within(card('Poulet, riz basmati, brocoli')).getByRole('button', { name: 'Actions du repas' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Modifier' }));
    const dialog = await screen.findByRole('dialog', { name: 'Modifier le repas' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Retirer la photo' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toMatchObject({ photo: null });
  });

  it('corrects the estimate', async () => {
    const { calls } = open('/meals', { 'PUT /hub/v1/meals/26143fc01060/estimate': { body: fixtures.mealEstimateCorrected } });
    await loaded();
    await userEvent.click(within(card("Skyr, flocons d'avoine, myrtilles")).getByRole('button', { name: 'Actions du repas' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Corriger l’estimation…' }));
    const dialog = await screen.findByRole('dialog', { name: 'Corriger l’estimation' });
    const protein = within(dialog).getByLabelText('Protéines');
    expect(protein).toHaveValue('27');
    await userEvent.clear(protein);
    await userEvent.type(protein, '400');
    expect(within(dialog).getByText('Entre 0 et 300.')).toBeInTheDocument();
    await userEvent.clear(protein);
    await userEvent.type(protein, '31,5');
    await userEvent.clear(within(dialog).getByLabelText('Glucides'));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ method: 'PUT', path: '/hub/v1/meals/26143fc01060/estimate' });
    expect(writes(calls)[0]!.body).toEqual({ protein_g: 31.5, kcal: 390, fat_g: 6, comment: 'Skyr 250 g, avoine 40 g, myrtilles.' });
  });

  it('asks for a new estimate, and says when estimates are off', async () => {
    const { calls } = open('/meals', {
      'POST /hub/v1/meals/36246033f836/estimate': { status: 503, body: fixtures.errorDisabled },
    });
    await loaded();
    await userEvent.click(within(card('Poulet, riz basmati, brocoli')).getByRole('button', { name: 'Actions du repas' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Relancer l’estimation' }));
    await waitFor(() => expect(toastText()).toContain('Les estimations automatiques sont désactivées sur le serveur.'));
    expect(writes(calls).map((c) => c.path)).toEqual(['/hub/v1/meals/36246033f836/estimate']);
  });

  it('deletes a meal behind its undo toast', async () => {
    const { calls } = open('/meals', { 'DELETE /hub/v1/meals/6855d7fdb742': { status: 204 } });
    await loaded();
    undoWindow.ms = 60_000;
    await userEvent.click(within(card("Pomme et une poignée d'amandes")).getByRole('button', { name: 'Actions du repas' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Supprimer' }));
    expect(screen.queryByText("Pomme et une poignée d'amandes")).toBeNull();
    expect(toastText()).toContain('Repas supprimé');
    await userEvent.click(within(document.querySelector<HTMLElement>('.toast-region')!).getByRole('button', { name: 'Annuler' }));
    expect(await screen.findByText("Pomme et une poignée d'amandes")).toBeInTheDocument();
    expect(writes(calls)).toHaveLength(0);

    // The undo window runs on the test's clock: on a slow runner a real one could lapse before the
    // checks below, send the DELETE and bring the meal back with the refetch.
    undoWindow.ms = 5000;
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    const apple = card("Pomme et une poignée d'amandes");
    apple.focus();
    fireEvent.keyDown(apple, { key: 'Delete' });
    expect(screen.queryByText("Pomme et une poignée d'amandes")).toBeNull();
    expect(writes(calls)).toHaveLength(0);
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms));
    vi.useRealTimers();
    await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toEqual(['DELETE /hub/v1/meals/6855d7fdb742']));
  });

  it('opens the photo viewer and closes it with Escape', async () => {
    open('/meals');
    await loaded();
    await userEvent.click(within(card('Poulet, riz basmati, brocoli')).getByRole('button', { name: 'Photo du repas' }));
    expect(screen.getByRole('dialog', { name: 'Photo du repas' })).toBeInTheDocument();
    await userEvent.keyboard('{Escape}');
    expect(screen.queryByRole('dialog', { name: 'Photo du repas' })).toBeNull();
  });

  describe('Avis de Sam', () => {
    const balanced: Advice = {
      balanced: true,
      headline: 'Une journée bien équilibrée',
      summary: 'Assez de protéines et de légumes.',
      suggestions: [],
      at: '2026-11-26T13:20:00Z',
      fresh: true,
    };
    const unbalanced: Advice = {
      balanced: false,
      headline: 'Il manque des légumes',
      summary: '',
      suggestions: [
        { text: 'Ajoute une poêlée de légumes au dîner.', recipe: null },
        { text: 'Un dal de lentilles pour finir la journée.', recipe: { id: 'dal-lentilles', title: 'Dal de lentilles corail' } },
      ],
      at: '2026-11-26T13:20:00Z',
      fresh: true,
    };
    const withAdvice = (advice: Advice | null, advising: boolean) => ({ body: { ...clone(fixtures.meals), advice, advising } });
    const adviceCard = () => screen.findByRole('region', { name: 'Avis de Sam' });

    it('shows a balanced day right after the totals', async () => {
      open('/meals', { 'GET /hub/v1/meals': withAdvice(balanced, false) });
      const region = await adviceCard();
      expect(within(region).getByRole('img', { name: 'Journée équilibrée' })).toBeInTheDocument();
      expect(region).toHaveTextContent('Une journée bien équilibrée');
      expect(region).toHaveTextContent('Assez de protéines et de légumes.');
      expect(region).toHaveTextContent('Avis de 14:20');
      expect(region).not.toHaveAttribute('aria-busy');
      expect(within(region).queryByRole('list')).toBeNull();
      expect(within(region).getByRole('button', { name: 'Redemander' })).toBeEnabled();
      const totals = screen.getByRole('region', { name: 'Journal alimentaire' });
      expect(totals.nextElementSibling).toBe(region);
    });

    it('lists what to change, a recipe as a link to it', async () => {
      open('/meals', { 'GET /hub/v1/meals': withAdvice(unbalanced, false) });
      const region = await adviceCard();
      expect(within(region).getByRole('img', { name: 'Journée à rééquilibrer' })).toBeInTheDocument();
      const list = within(region).getByRole('list', { name: 'Suggestions de Sam' });
      expect(within(list).getAllByRole('listitem').map((item) => item.textContent)).toEqual([
        'Ajoute une poêlée de légumes au dîner.',
        'Un dal de lentilles pour finir la journée.Dal de lentilles corail',
      ]);
      expect(within(list).getAllByRole('link')).toHaveLength(1);
      expect(within(list).getByRole('link', { name: /Dal de lentilles corail/ })).toHaveAttribute('href', '/lineup/guide/dal-lentilles');
    });

    it('says Sam is looking while the first advice is under way', async () => {
      open('/meals', { 'GET /hub/v1/meals': withAdvice(null, true) });
      const region = await adviceCard();
      expect(region).toHaveAttribute('aria-busy', 'true');
      expect(within(region).getByRole('status')).toHaveTextContent('Sam regarde ta journée…');
      expect(within(region).queryByRole('button')).toBeNull();
    });

    it('dims an advice the meals outdated while a new one is under way', async () => {
      open('/meals', { 'GET /hub/v1/meals': withAdvice({ ...unbalanced, fresh: false }, true) });
      const region = await adviceCard();
      expect(region).toHaveClass('is-dimmed');
      expect(region).toHaveAttribute('aria-busy', 'true');
      expect(within(region).getByRole('status')).toHaveTextContent('Sam met à jour son avis…');
      expect(within(region).getByRole('button', { name: 'Redemander' })).toBeDisabled();
    });

    it('says an outdated advice is outdated when nothing is under way', async () => {
      open('/meals', { 'GET /hub/v1/meals': withAdvice({ ...balanced, fresh: false }, false) });
      const region = await adviceCard();
      expect(region).not.toHaveClass('is-dimmed');
      expect(within(region).getByRole('status')).toHaveTextContent('Tes repas ont changé depuis cet avis.');
      expect(within(region).getByRole('button', { name: 'Redemander' })).toBeEnabled();
    });

    it('asks for a new advice with Redemander', async () => {
      let advising = false;
      const { calls } = open('/meals', {
        'GET /hub/v1/meals': () => withAdvice(balanced, advising),
        'POST /hub/v1/meals/advice': () => {
          advising = true;
          return { status: 202, body: { advice: balanced, advising: true } };
        },
      });
      const region = await adviceCard();
      await userEvent.click(within(region).getByRole('button', { name: 'Redemander' }));
      await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toEqual(['POST /hub/v1/meals/advice?date=2026-11-26']));
      expect(writes(calls)[0]!.body).toBeUndefined();
      expect(await within(region).findByText('Sam met à jour son avis…')).toBeInTheDocument();
      expect(within(region).getByRole('button', { name: 'Redemander' })).toBeDisabled();
    });

    it('offers to ask on a day without advice, and says when advice is off', async () => {
      const { calls } = open('/meals', {
        'GET /hub/v1/meals': withAdvice(null, false),
        'POST /hub/v1/meals/advice': { status: 503, body: fixtures.errorDisabled },
      });
      await loaded();
      expect(screen.queryByRole('region', { name: 'Avis de Sam' })).toBeNull();
      await userEvent.click(screen.getByRole('button', { name: 'Demander l’avis de Sam' }));
      await waitFor(() => expect(toastText()).toContain('Les estimations automatiques sont désactivées sur le serveur.'));
      expect(within(document.querySelector<HTMLElement>('.toast-region')!).queryByRole('button', { name: 'Réessayer' })).toBeNull();
      expect(writes(calls).map((c) => c.path)).toEqual(['/hub/v1/meals/advice?date=2026-11-26']);
    });

    it('shows nothing from an older server, nor on a day without meals', async () => {
      open('/meals', {
        'GET /hub/v1/meals': (_init, url) => {
          const date = url.searchParams.get('date');
          if (date === '2026-11-26') {
            const { advice: _advice, advising: _advising, ...older } = clone(fixtures.meals);
            return { body: older };
          }
          return { body: { ...clone(fixtures.mealsEmpty), date, advice: null, advising: false } };
        },
      });
      await loaded();
      expect(screen.queryByRole('region', { name: 'Avis de Sam' })).toBeNull();
      expect(screen.queryByRole('button', { name: 'Demander l’avis de Sam' })).toBeNull();
      expect(screen.queryByRole('button', { name: 'Redemander' })).toBeNull();

      await userEvent.click(screen.getByRole('button', { name: 'Jour précédent' }));
      expect(await screen.findByText('Rien de noté ce jour-là.')).toBeInTheDocument();
      expect(screen.queryByRole('region', { name: 'Avis de Sam' })).toBeNull();
      expect(screen.queryByRole('button', { name: 'Demander l’avis de Sam' })).toBeNull();
    });
  });

  it('says it is offline when nothing is in memory', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    vi.mocked(fetch).mockImplementation(async (input) => {
      if (String(input).includes('/meals')) throw new TypeError('Failed to fetch');
      return new Response(JSON.stringify(fixtures.overview), { status: 200, headers: { 'Content-Type': 'application/json' } });
    });
    renderApp('/meals');
    expect(await screen.findByText('Hors ligne, et rien en mémoire pour l’instant.')).toBeInTheDocument();
  });
});
