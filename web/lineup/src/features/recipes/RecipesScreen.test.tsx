import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { GuideSummary } from '../../api/guides';
import { cookingStore } from '../../shared/persoState';
import { undoWindow } from '../../shared/staging';
import { timers } from '../../shared/timers';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { assistantPoll } from './assistantRequest';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const NBSP = ' ';
const NNBSP = ' ';
const RECIPE = 'poulet-riz-brocoli';
const GUIDE = 'detartrer-la-machine-a-cafe';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  undoWindow.ms = 30;
  assistantPoll.ms = 20;
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  undoWindow.ms = 5000;
  assistantPoll.ms = 3000;
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/guides': { body: fixtures.guides },
    [`GET /hub/v1/guides/${RECIPE}`]: { body: fixtures.guideRecipe },
    [`GET /hub/v1/guides/${GUIDE}`]: { body: fixtures.guideSteps },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

/** Text matchers fold no-break spaces into plain ones; the toast's raw text keeps them. */
const fold = (text: string) => text.replace(/[  ]/g, ' ');
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');
const recipeTitle = () => screen.findByRole('heading', { level: 1, name: 'Poulet, riz et brocoli' });

async function openMenuItem(name: string) {
  await userEvent.click(screen.getByRole('button', { name: 'Plus' }));
  await userEvent.click(screen.getByRole('menuitem', { name }));
}

beforeEach(() => {
  window.localStorage.setItem('lineup.sidebar.health', 'open');
});

describe('Recettes and Guides', () => {
  it('lists the recipes, then the guides, each with its steps and time', async () => {
    const { router } = open('/recipes');
    expect(await screen.findByRole('heading', { level: 1, name: 'Recettes' })).toBeInTheDocument();
    const row = await screen.findByRole('link', { name: /Poulet, riz et brocoli/ });
    expect(row).toHaveTextContent(fold(`5 étapes·45${NBSP}min`));
    expect(screen.queryByText('Programme haut du corps')).toBeNull();
    expect(screen.queryByText('Détartrer la machine à café')).toBeNull();

    await router.navigate('/guides');
    expect(await screen.findByRole('heading', { level: 1, name: 'Pas à pas' })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /Détartrer la machine à café/ })).toHaveTextContent(fold(`3 étapes·30${NBSP}min`));
  });

  it('says when there is nothing yet', async () => {
    open('/recipes', { 'GET /hub/v1/guides': { body: fixtures.guidesEmpty } });
    expect(await screen.findByText(fold(`Rien ici pour l’instant${NNBSP}: demande à Sam.`))).toBeInTheDocument();
  });

  it('says what a guide is for when there is none, and asks Sam for one', async () => {
    const running = { request: { ...fixtures.assistantRequest.request, status: 'running' } };
    const { calls, router } = open('/guides', {
      'GET /hub/v1/guides': { body: fixtures.guidesEmpty },
      'POST /hub/v1/assistant/requests': { status: 202, body: fixtures.assistantRequest },
      'GET /hub/v1/assistant/requests/r_fabb875a635c': { body: running },
    });
    expect(await screen.findByText(/utilise Projets/)).toBeInTheDocument();
    await screen.findByText(/Rien ici pour l’instant/);
    const [, empty] = screen.getAllByRole('button', { name: 'Demander à Sam' });
    await userEvent.click(empty!);
    const dialog = await screen.findByRole('dialog', { name: 'Demander à Sam' });
    expect(within(dialog).queryByRole('textbox', { name: 'Ingrédients' })).toBeNull();
    expect(within(dialog).getByRole('button', { name: /Envoyer/ })).toBeDisabled();

    await userEvent.type(within(dialog).getByRole('textbox', { name: /Que veux-tu faire/ }), 'changer un robinet');
    const text = `Écris-moi un guide pas à pas${NNBSP}: changer un robinet. Enregistre-le dans mes guides.`;
    expect(within(dialog).getByRole('textbox', { name: 'Message à Sam' })).toHaveValue(text);
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));

    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ text });
    expect(await screen.findByText('Sam écrit ton guide…')).toBeInTheDocument();
    // The recipes' list says nothing of a guide being written.
    await router.navigate('/recipes');
    await screen.findByRole('heading', { level: 1, name: 'Recettes' });
    expect(screen.queryByText('Sam écrit ton guide…')).toBeNull();
  });

  it('opens a programme as Sport’s screen', async () => {
    open('/guide/programme-haut-du-corps', { 'GET /hub/v1/guides/programme-haut-du-corps': { body: fixtures.guideWorkout } });
    expect(await screen.findByRole('heading', { name: 'Programme haut du corps' })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { level: 1, name: 'Recettes' })).toBeNull();
  });

  it('shows a recipe beside the list, its quantities for more servings, and keeps the ticks', async () => {
    const view = open(`/guide/${RECIPE}`);
    await recipeTitle();
    expect(screen.getByText('Recette')).toBeInTheDocument();
    const checklist = screen.getByRole('region', { name: 'Ingrédients' });
    expect(within(checklist).getByRole('heading', { level: 3, name: 'Protéines' })).toBeInTheDocument();
    expect(within(checklist).getByText('800 g')).toBeInTheDocument();

    await userEvent.click(screen.getByRole('button', { name: 'Une portion de plus' }));
    await userEvent.click(screen.getByRole('button', { name: 'Une portion de plus' }));
    expect(within(checklist).getByText('6 boîtes')).toBeInTheDocument();
    expect(within(checklist).getByText(fold(`1${NNBSP}200 g`))).toBeInTheDocument();
    expect(within(checklist).getByText('480 g')).toBeInTheDocument();
    expect(within(checklist).getByText('3 têtes')).toBeInTheDocument();
    expect(within(checklist).getByText('La recette est écrite pour 4 boîtes.')).toBeInTheDocument();

    await userEvent.click(within(checklist).getByRole('checkbox', { name: /Brocoli/ }));
    expect(within(checklist).getByText('1 sur 5')).toBeInTheDocument();
    view.unmount();

    open(`/guide/${RECIPE}`);
    await recipeTitle();
    expect(screen.getByRole('checkbox', { name: /Brocoli/ })).toBeChecked();
    await userEvent.click(screen.getByRole('button', { name: 'Tout décocher' }));
    expect(screen.getByRole('checkbox', { name: /Brocoli/ })).not.toBeChecked();
  });

  it('starts a step’s timer, and says when it runs already', async () => {
    open(`/guide/${RECIPE}`);
    await recipeTitle();
    await userEvent.click(screen.getByRole('button', { name: `Lancer le minuteur Riz, 11${NBSP}min` }));
    const timer = timers.find(`${RECIPE}:1`);
    expect(timer).toMatchObject({ label: 'Riz', guide: 'Poulet, riz et brocoli', guideId: RECIPE, total: 660 });
    expect(await screen.findByRole('heading', { name: 'Minuteurs en cours' })).toBeInTheDocument();

    // Started in another tab meanwhile: this one has not heard of it yet.
    window.localStorage.setItem(
      'lineup.timers.v1',
      JSON.stringify([timer, { ...timer!, key: `${RECIPE}:2`, label: 'Poulet au four', total: 1200 }]),
    );
    await userEvent.click(screen.getByRole('button', { name: `Lancer le minuteur Poulet au four, 20${NBSP}min` }));
    expect(toastText()).toContain(`«${NNBSP}Poulet au four${NNBSP}» tourne déjà.`);
  });

  it('cooks step by step to “Terminé”, the step kept on the way', async () => {
    const { router } = open(`/guide/${RECIPE}`);
    await recipeTitle();
    await userEvent.click(screen.getByRole('button', { name: 'Commencer pas à pas' }));
    const stepper = await screen.findByRole('dialog', { name: 'Poulet, riz et brocoli' });
    expect(within(stepper).getByText('Étape 1 sur 5')).toBeInTheDocument();
    expect(within(stepper).getByText('Préchauffer le four à 200 °C.')).toBeInTheDocument();
    expect(cookingStore.get()[RECIPE]).toBeUndefined();

    await userEvent.click(within(stepper).getByRole('button', { name: /Suivant/ }));
    expect(within(stepper).getByText('Étape 2 sur 5')).toBeInTheDocument();
    expect(cookingStore.get()[RECIPE]).toMatchObject({ index: 1, total: 5, kind: 'recipe' });
    expect(within(stepper).getByRole('button', { name: `Lancer le minuteur Riz, 11${NBSP}min` })).toBeInTheDocument();
    await userEvent.keyboard('{ArrowRight}{ArrowRight}{ArrowRight}');
    expect(within(stepper).getByText('Étape 5 sur 5')).toBeInTheDocument();

    await userEvent.click(within(stepper).getByRole('button', { name: 'Ingrédients' }));
    expect(await screen.findByRole('dialog', { name: 'Ingrédients' })).toBeInTheDocument();
    await userEvent.click(within(screen.getByRole('dialog', { name: 'Ingrédients' })).getByRole('button', { name: 'Fermer' }));

    await userEvent.click(within(stepper).getByRole('button', { name: /Terminé/ }));
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Poulet, riz et brocoli' })).toBeNull());
    expect(toastText()).toContain(`Bon appétit${NNBSP}!`);
    expect(cookingStore.get()[RECIPE]).toBeUndefined();
    expect(router.state.location.search).toBe('');
  });

  it('resumes the step kept on the device', async () => {
    cookingStore.set({ [RECIPE]: { index: 2, total: 5, title: 'Poulet, riz et brocoli', kind: 'recipe', updated: NOW.getTime() } });
    open(`/guide/${RECIPE}`);
    await recipeTitle();
    expect(screen.getByText('Étape 3 sur 5')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Reprendre pas à pas' }));
    expect(within(await screen.findByRole('dialog', { name: 'Poulet, riz et brocoli' })).getByText('Étape 3 sur 5')).toBeInTheDocument();
  });
});

describe('Recipe actions', () => {
  it('adds a recipe as a meal, by halves, with the moment of the time', async () => {
    const { calls, router } = open(`/guide/${RECIPE}`, {
      'POST /hub/v1/meals': { status: 201, body: fixtures.mealFromRecipe },
    });
    await recipeTitle();
    await openMenuItem('Ajouter comme repas');
    const dialog = await screen.findByRole('dialog', { name: 'Ajouter comme repas' });
    expect(within(dialog).getByText(fold(`La recette fait${NNBSP}: 4 boîtes`))).toBeInTheDocument();
    expect(within(dialog).getByRole('radio', { name: 'Collation' })).toBeChecked();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Une demi-portion de plus' }));
    expect(within(dialog).getByText('1,5 portion')).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter' }));

    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    const [post] = writes(calls);
    expect(post!.path).toBe('/hub/v1/meals');
    expect(post!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(post!.body).toEqual({
      date: '2026-11-26',
      time: '15:35',
      moment: 'snack',
      text: 'Poulet, riz et brocoli',
      photo: '',
      tz: 'Europe/Paris',
      recipe: { id: RECIPE, portions: 1.5 },
    });
    await waitFor(() => expect(toastText()).toContain(`Ajouté au journal${NNBSP}: Poulet, riz et brocoli`));
    await userEvent.click(within(document.querySelector<HTMLElement>('.toast-region')!).getByRole('button', { name: 'Voir' }));
    expect(router.state.location.pathname).toBe('/lineup/meals/2026-11-26');
  });

  it('edits a recipe on top of its rev, dropping empty lines', async () => {
    const { calls } = open(`/guide/${RECIPE}`, {
      [`PUT /hub/v1/guides/${RECIPE}`]: { body: fixtures.guideUpdated },
    });
    await recipeTitle();
    await openMenuItem('Modifier');
    const dialog = await screen.findByRole('dialog', { name: 'Modifier la recette' });
    const title = within(dialog).getByPlaceholderText('Titre');
    await userEvent.clear(title);
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(within(dialog).getByText('Un titre, au moins.')).toBeInTheDocument();
    expect(writes(calls)).toHaveLength(0);

    await userEvent.type(title, 'Poulet, riz, brocoli et citron');
    await userEvent.clear(within(dialog).getByRole('textbox', { name: 'Portions' }));
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Portions' }), '5 boîtes');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Cinq minutes de plus' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter un ingrédient' }));
    const added = within(dialog).getByRole('group', { name: 'Ingrédient 6' });
    await userEvent.type(within(added).getByRole('textbox', { name: 'Quantité' }), '1');
    await userEvent.type(within(added).getByRole('textbox', { name: 'Ingrédient' }), 'Citron');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter un ingrédient' }));
    // The first step goes down one.
    await userEvent.click(within(within(dialog).getByRole('group', { name: 'Étape 1' })).getByRole('button', { name: 'Descendre' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter une étape' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));

    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    const [put] = writes(calls);
    expect(put!.method).toBe('PUT');
    expect(put!.path).toBe(`/hub/v1/guides/${RECIPE}`);
    expect(put!.headers.get('If-Match')).toBe('"7ae8533a7e0b4e51"');
    const body = put!.body as { title: string; servings: string; duration_minutes: number; ingredients: unknown[]; steps: { title: string }[] };
    expect(body).toMatchObject({ id: RECIPE, kind: 'recipe', title: 'Poulet, riz, brocoli et citron', servings: '5 boîtes', duration_minutes: 50 });
    expect(body.ingredients).toHaveLength(6);
    expect(body.ingredients[5]).toEqual({ name: 'Citron', quantity: '1', group: '' });
    expect(body.steps.map((step) => step.title)).toEqual(['Riz', 'Préchauffer', 'Poulet', 'Brocoli', 'Boîtes']);
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Modifier la recette' })).toBeNull());
    expect(toastText()).toContain('Recette enregistrée');
  });

  it('keeps the draft on a 412 and takes the version saved elsewhere on request', async () => {
    let tries = 0;
    const { calls } = open(`/guide/${RECIPE}`, {
      [`PUT /hub/v1/guides/${RECIPE}`]: () => {
        tries += 1;
        return tries === 1 ? { status: 412, body: fixtures.errorGuideChanged } : { body: fixtures.guideUpdated };
      },
    });
    await recipeTitle();
    await openMenuItem('Modifier');
    const dialog = await screen.findByRole('dialog', { name: 'Modifier la recette' });
    await userEvent.type(within(dialog).getByPlaceholderText('Titre'), ' maison');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));

    expect(await within(dialog).findByText('Version enregistrée ailleurs')).toBeInTheDocument();
    expect(within(dialog).getByText('Modifié ailleurs entre-temps. Voici la dernière version.')).toBeInTheDocument();
    expect(within(dialog).getByPlaceholderText('Titre')).toHaveValue('Poulet, riz et brocoli maison');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Reprendre cette version' }));
    expect(within(dialog).getByPlaceholderText('Titre')).toHaveValue('Poulet, riz et brocoli');
    expect(within(dialog).getByRole('textbox', { name: 'Portions' })).toHaveValue('5 boîtes');
    expect(within(dialog).queryByText('Version enregistrée ailleurs')).toBeNull();

    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(2));
    expect(writes(calls)[1]!.headers.get('If-Match')).toBe('"d247c3123f7a819d"');
  });

  it('names a field the server refuses under it', async () => {
    open(`/guide/${RECIPE}`, {
      [`PUT /hub/v1/guides/${RECIPE}`]: {
        status: 422,
        body: { detail: 'A timer is at most 86400 seconds.', code: 'invalid', field: 'steps[1].timer' },
      },
    });
    await recipeTitle();
    await openMenuItem('Modifier');
    const dialog = await screen.findByRole('dialog', { name: 'Modifier la recette' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    const step = within(dialog).getByRole('group', { name: 'Étape 2' });
    expect(await within(step).findByText('A timer is at most 86400 seconds.')).toBeInTheDocument();
  });

  it('deletes after the undo window, and not when undone', async () => {
    const { calls, router } = open(`/guide/${RECIPE}`, {
      [`DELETE /hub/v1/guides/${RECIPE}`]: { status: 204 },
    });
    await recipeTitle();
    await openMenuItem('Supprimer la recette');
    const confirm = await screen.findByRole('alertdialog', { name: `Supprimer cette recette${NNBSP}?` });
    expect(confirm).toHaveTextContent(fold(`Elle reste 30 jours dans la corbeille${NNBSP}: Sam peut la remettre si tu le lui demandes.`));
    // The undo window runs on the test's clock: on a slow runner a real one could lapse before
    // "Annuler" is clicked and send the DELETE.
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    fireEvent.click(within(confirm).getByRole('button', { name: 'Supprimer' }));
    await act(() => vi.advanceTimersByTimeAsync(0));

    // Back on the list, the row gone behind "Annuler".
    expect(router.state.location.pathname).toBe('/lineup/recipes');
    expect(screen.queryByRole('link', { name: /Poulet, riz et brocoli/ })).toBeNull();
    expect(toastText()).toContain('Recette supprimée');
    fireEvent.click(within(document.querySelector<HTMLElement>('.toast-region')!).getByRole('button', { name: 'Annuler' }));
    expect(screen.getByRole('link', { name: /Poulet, riz et brocoli/ })).toBeInTheDocument();
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms * 2));
    expect(writes(calls)).toHaveLength(0);
    vi.useFakeTimers({ toFake: ['Date'], now: NOW });

    // From the list, with the row's key, and this time left to go.
    screen.getByRole('link', { name: /Poulet, riz et brocoli/ }).focus();
    await userEvent.keyboard('{Delete}');
    await userEvent.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Supprimer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ method: 'DELETE', path: `/hub/v1/guides/${RECIPE}` });
  });

  it('asks Sam with the text alone, then shows the recipes it saved', async () => {
    const found: GuideSummary = {
      id: 'salade-de-courgettes-feta-citron',
      kind: 'recipe',
      title: 'Salade de courgettes, feta et citron',
      description: '',
      updated_at: '2026-11-26T14:36:00Z',
      steps: 4,
      duration_minutes: 15,
      space: 'perso',
    };
    // The request runs until the test lets it finish, so "Sam cherche…" shows on any runner.
    let finish = false;
    let done = false;
    let polled = 0;
    const { calls, router } = open('/recipes', {
      'POST /hub/v1/assistant/requests': { status: 202, body: fixtures.assistantRequest },
      'GET /hub/v1/assistant/requests/r_fabb875a635c': () => {
        polled += 1;
        if (!finish || polled < 2) return { body: { request: { ...fixtures.assistantRequest.request, status: 'running' } } };
        done = true;
        return { body: fixtures.assistantRequestDone };
      },
      'GET /hub/v1/guides': () => {
        const list = clone(fixtures.guides);
        if (done) list.guides.unshift(found);
        return { body: list };
      },
    });
    await screen.findByRole('link', { name: /Poulet, riz et brocoli/ });
    await userEvent.click(screen.getByRole('button', { name: 'Demander à Sam' }));
    const dialog = await screen.findByRole('dialog', { name: 'Demander à Sam' });
    const message = within(dialog).getByRole('textbox', { name: 'Message à Sam' });
    expect(message).toHaveValue('Propose-moi 3 recettes. Enregistre-les dans mes recettes.');

    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Ingrédients' }), 'courgette, feta{Enter}');
    expect(within(dialog).getByRole('button', { name: 'Retirer courgette' })).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: 'Retirer feta' })).toBeInTheDocument();
    await userEvent.selectOptions(within(dialog).getByRole('combobox', { name: 'Temps maximum' }), '30');
    expect(message).toHaveValue(`Propose-moi 3 recettes avec${NNBSP}: courgette et feta. 30 minutes maximum. Enregistre-les dans mes recettes.`);

    // Once edited, the message is the person's: the options no longer rewrite it.
    await userEvent.type(message, ' Sans four.');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Une recette de moins' }));
    expect(message).toHaveValue(
      `Propose-moi 3 recettes avec${NNBSP}: courgette et feta. 30 minutes maximum. Enregistre-les dans mes recettes. Sans four.`,
    );
    await userEvent.click(within(dialog).getByRole('button', { name: 'Réécrire d’après les options' }));
    expect(message).toHaveValue(`Propose-moi 2 recettes avec${NNBSP}: courgette et feta. 30 minutes maximum. Enregistre-les dans mes recettes.`);
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));

    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    const [post] = writes(calls);
    expect(post!.path).toBe('/hub/v1/assistant/requests');
    expect(post!.body).toEqual({
      text: `Propose-moi 2 recettes avec${NNBSP}: courgette et feta. 30 minutes maximum. Enregistre-les dans mes recettes.`,
    });
    expect(post!.headers.get('Idempotency-Key')).toBeTruthy();
    await waitFor(() => expect(toastText()).toContain(`Demande envoyée${NNBSP}: Sam répond dans le chat.`));
    expect(await screen.findByText('Sam cherche des recettes…')).toBeInTheDocument();

    finish = true;
    expect(await screen.findByText('1 nouvelle recette de Sam')).toBeInTheDocument();
    expect(calls.filter((call) => call.path === '/hub/v1/assistant/requests/r_fabb875a635c').length).toBeGreaterThanOrEqual(2);
    expect(await screen.findByRole('link', { name: /Salade de courgettes/ })).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Voir' }));
    expect(router.state.location.pathname).toBe('/lineup/guide/salade-de-courgettes-feta-citron');
  });

  it('starts from the recipe’s ingredients, and says when Sam is asked too often', async () => {
    open(`/guide/${RECIPE}`, { 'POST /hub/v1/assistant/requests': { status: 429, body: fixtures.errorRateLimited } });
    await recipeTitle();
    await openMenuItem('Demander à Sam');
    const dialog = await screen.findByRole('dialog', { name: 'Demander à Sam' });
    expect(within(dialog).getByRole('button', { name: 'Retirer filets de poulet' })).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: 'Retirer paprika fumé' })).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));
    await waitFor(() => expect(toastText()).toContain('Trop de tentatives. Réessaie dans une minute.'));
    expect(screen.getByRole('dialog', { name: 'Demander à Sam' })).toBeInTheDocument();
  });

  it('stops asking about a request the server forgot', async () => {
    window.localStorage.setItem('lineup.assistant-request.v1', JSON.stringify({ ...fixtures.assistantRequest.request, status: 'running' }));
    const { calls } = open('/recipes', {
      'GET /hub/v1/assistant/requests/r_fabb875a635c': { status: 404, body: { detail: 'Not found.', code: 'not_found' } },
    });
    // The server's answer waits for the test, so the request shows until then on any runner.
    let forget!: () => void;
    const forgotten = new Promise<void>((resolve) => {
      forget = resolve;
    });
    const answer = vi.mocked(fetch).getMockImplementation()!;
    vi.mocked(fetch).mockImplementation(async (input, init) => {
      if (String(input).includes('/hub/v1/assistant/requests/')) await forgotten;
      return answer(input, init);
    });
    const asked = () => calls.filter((call) => call.path.startsWith('/hub/v1/assistant/requests/')).length;

    expect(await screen.findByText('Sam cherche des recettes…')).toBeInTheDocument();
    // The first ask has left and waits for its answer.
    await waitFor(() => expect(vi.mocked(fetch).mock.calls.some(([input]) => String(input).includes('/hub/v1/assistant/requests/'))).toBe(true));
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    forget();
    await act(() => vi.advanceTimersByTimeAsync(0));
    expect(screen.queryByText('Sam cherche des recettes…')).toBeNull();
    expect(asked()).toBe(1);
    await act(() => vi.advanceTimersByTimeAsync(assistantPoll.ms * 10));
    expect(asked()).toBe(1);
  });
});
