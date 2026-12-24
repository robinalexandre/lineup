import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { undoWindow } from '../../shared/staging';
import { clone, fixtures } from '../../test/fixtures';
import { runQuestion } from './handoffsModel';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const NBSP = ' ';
const NNBSP = ' ';
const PLAIN = '2026-11-25-payments-review';
const IMPORTER = '2026-11-26-fix-the-importer';
const SALON = '2026-11-24-salon-ideas';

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
    'GET /hub/v1/handoffs': { body: fixtures.handoffs },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

async function openNote(id: string, routes: MockRoutes = {}) {
  const view = open(`/handoff/${id}`, routes);
  const title = fixtures.handoffs.handoffs.find((h) => h.id === id)!.title;
  await screen.findByRole('heading', { level: 2, name: title });
  return view;
}

const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');
const section = (name: RegExp) => screen.getByRole('region', { name });
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const stateCard = () => document.querySelector('.state-card') as HTMLElement;

describe('Handoffs', () => {
  it('lists what waits for you, what is open, and the closed ones folded', async () => {
    open('/handoff');
    await screen.findByRole('region', { name: /À toi/ });
    const forYou = section(/À toi/);
    const titles = within(forYou)
      .getAllByRole('link')
      .map((link) => link.querySelector('.row__title')?.textContent);
    // Newest first, each repo's group where its newest note falls.
    expect(titles).toEqual([
      'Fix the statement importer',
      'Stabiliser le test e2e du paiement',
      'Continuer la revue des remboursements',
    ]);
    // Grouped by the tail of the repo.
    expect(within(forYou).getByText('widgets')).toBeInTheDocument();
    expect(within(forYou).getByText('shop-api')).toBeInTheDocument();

    const importer = within(forYou).getByRole('link', { name: /Fix the statement importer/ });
    expect(importer).toHaveTextContent('Attend ta réponse');
    expect(importer).toHaveTextContent('À approuver sur windows');
    expect(within(forYou).getByRole('link', { name: /Stabiliser/ })).toHaveTextContent('Échoué');
    expect(within(forYou).getByRole('link', { name: /Continuer la revue/ })).toHaveTextContent('de windows');

    const open_ = section(/Ouverts/);
    expect(within(open_).getByRole('link', { name: /dépendances de test/ })).toHaveTextContent('En cours');
    expect(within(open_).getByRole('link', { name: /Nettoyer/ }).textContent).toContain(`Prévu demain 8${NBSP}h${NBSP}00`);
    expect(within(open_).getByRole('link', { name: /Idées pour le salon/ })).toHaveTextContent('de l’iPhone');
    // A run that finished waits for nothing: it is only still open.
    expect(within(open_).getByRole('link', { name: /Rédiger la doc/ })).toBeInTheDocument();
    // Pro and Perso notes side by side: each row says its space.
    expect(within(open_).getByRole('link', { name: /Idées pour le salon/ })).toHaveTextContent('Perso');

    const closed = section(/Terminés/);
    expect(within(closed).queryAllByRole('link')).toHaveLength(0);
    await userEvent.click(within(closed).getByRole('button', { name: /Terminés/ }));
    expect(within(closed).getByRole('link', { name: /Essai du nouveau cache/ })).toHaveTextContent('Annulé');
  });

  it('says when there is no note', async () => {
    open('/handoff', { 'GET /hub/v1/handoffs': { body: fixtures.handoffsEmpty } });
    expect(await screen.findByText('Aucun handoff.')).toBeInTheDocument();
  });

  it('shows a plain note: chips, markdown body, the resume command and "Envoyer à Sam"', async () => {
    await openNote(PLAIN);
    const article = screen.getByRole('article');
    expect(article).toHaveTextContent('De windows');
    expect(article.textContent).toContain(`Écrit le 25 nov. à 18${NBSP}h${NBSP}40`);
    expect(within(article).getByLabelText('Dépôt contoso/shop-api')).toBeInTheDocument();
    expect(stateCard()).toHaveTextContent('À reprendre, écrit sur windows');
    expect(stateCard()).toHaveTextContent(`claude "pick up the handoff ${PLAIN}"`);
    expect(within(article).getByRole('heading', { level: 3, name: 'Goal' })).toBeInTheDocument();
    expect(within(article).getByRole('heading', { level: 3, name: 'Next steps' })).toBeInTheDocument();
    expect(within(article).getByText('refunds/partial.py').tagName).toBe('CODE');
    expect(within(article).getByRole('button', { name: 'Modifier' })).toBeInTheDocument();
    expect(within(stateCard()).getByRole('button', { name: 'Envoyer à Sam' })).toBeInTheDocument();
  });

  it('keeps a note that runs by itself read-only, its report apart', async () => {
    await openNote(IMPORTER);
    const article = screen.getByRole('article');
    expect(within(article).queryByRole('button', { name: 'Modifier' })).toBeNull();
    expect(article.textContent).toContain(`Ce handoff s’exécute seul sur un ordinateur${NNBSP}: il se change là-bas.`);
    // The question and its answer field first, then how to restart, open on a wide screen.
    expect(stateCard()).toHaveTextContent('Approuve d’abord ce handoff sur windows');
    expect(stateCard()).toHaveTextContent('Lineup ne lance que les notes que tu as approuvées sur cet ordinateur.');
    expect(stateCard().querySelector('.state-card__question')).toHaveTextContent('Should the old statements be imported again');
    expect(within(stateCard()).getByRole('textbox', { name: 'Réponse pour windows' })).toBeInTheDocument();
    expect(stateCard().querySelector('.state-card__steps')).toHaveTextContent('Sur windows, lance cette commande');
    expect(within(stateCard()).getAllByRole('listitem')).toHaveLength(4);
    expect(stateCard()).toHaveTextContent(`handoff.sh sign '${IMPORTER}'`);
    expect(within(stateCard()).getByRole('button', { name: 'Copier la commande' })).toHaveClass('button--primary');
    expect(within(article).getByRole('region', { name: 'Rapport de windows' })).toHaveTextContent(
      'Should the old statements be imported again',
    );
    expect(within(article).getByRole('button', { name: 'Lire le rapport' })).toBeInTheDocument();
    expect(within(article).queryByRole('button', { name: 'Envoyer à Sam' })).toBeNull();
  });

  it('replies to a run that waits for an answer', async () => {
    const { calls } = await openNote(IMPORTER, {
      [`POST /hub/v1/handoffs/${IMPORTER}/reply`]: { body: fixtures.handoffReplied },
    });
    const field = screen.getByRole('textbox', { name: 'Réponse pour windows' });
    expect(field.closest('details')).not.toHaveAttribute('open');
    await userEvent.click(screen.getByText('Ajouter un mot quand même'));
    expect(screen.getByText(/Ta réponse est ajoutée à la note, mais ne relance pas le run/)).toBeInTheDocument();
    await userEvent.type(field, 'Only the new ones, from November.');
    await userEvent.keyboard('{Control>}{Enter}{/Control}');
    await waitFor(() => expect(toastText()).toContain('Réponse ajoutée à la note'));
    const post = writes(calls)[0]!;
    expect(post.body).toEqual({ text: 'Only the new ones, from November.' });
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(screen.getByRole('region', { name: 'Ta réponse' })).toHaveTextContent('Only the new ones, from November.');
    expect(field).toHaveValue('');
  });

  it('keeps "Terminer" in the menu while an answer is pending, the note folded under the steps', async () => {
    await openNote(IMPORTER);
    const article = screen.getByRole('article');
    expect(within(article).queryByRole('button', { name: 'Terminer' })).toBeNull();
    await userEvent.click(within(article).getByRole('button', { name: 'Plus' }));
    expect(screen.getByRole('menuitem', { name: 'Terminer' })).toBeInTheDocument();
    const [note] = stateCard().querySelectorAll('details');
    expect(note).toHaveTextContent('Ajouter un mot quand même');
    expect(note).not.toHaveAttribute('open');
    expect(article).toHaveTextContent(/Peut modifier (les fichiers|et pousser le code)/);
  });

  it('jumps to the reply field with R', async () => {
    await openNote(IMPORTER);
    await userEvent.keyboard('r');
    expect(screen.getByRole('textbox', { name: 'Réponse pour windows' })).toHaveFocus();
  });

  it('says why a reply was refused on a run that has not come back', async () => {
    await openNote(IMPORTER, {
      [`POST /hub/v1/handoffs/${IMPORTER}/reply`]: { status: 409, body: fixtures.errorRunsByItself },
    });
    await userEvent.type(screen.getByRole('textbox', { name: 'Réponse pour windows' }), 'Go on.');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter à la note' }));
    expect((await screen.findByRole('alert')).textContent).toContain('Ce handoff s’exécute seul');
  });

  it('sends a plain note to Sam and shows the job', async () => {
    const { calls } = await openNote(PLAIN, {
      [`POST /hub/v1/handoffs/${PLAIN}/assistant`]: { body: fixtures.handoffSentToAssistant },
    });
    await userEvent.click(within(stateCard()).getByRole('button', { name: 'Envoyer à Sam' }));
    await waitFor(() => expect(toastText()).toContain('Sam lance le job 3f2a'));
    expect(stateCard()).toHaveTextContent('Envoyé à Sam · job 3f2a');
    expect(within(stateCard()).queryByRole('button', { name: 'Envoyer à Sam' })).toBeNull();
    const post = writes(calls)[0]!;
    expect(post.path).toBe(`/hub/v1/handoffs/${PLAIN}/assistant`);
    expect(post.headers.get('If-Match')).toBe('"ab4d854557d5e4074cb4068574c3d37643033e54"');
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it.each([
    ['needs_repo', 409, `Ce handoff ne nomme aucun dépôt GitHub${NNBSP}: Sam ne peut pas le lancer.`],
    ['jobs_off', 503, 'Les jobs de code sont coupés sur le serveur.'],
    ['too_long', 422, `Trop long pour un job${NNBSP}: raccourcis l’objectif ou les prochaines étapes.`],
    ['runs_by_itself', 409, `Ce handoff s’exécute seul${NNBSP}: il se change sur l’ordinateur.`],
  ])('says why Sam cannot take it (%s), with no retry', async (code, status, message) => {
    await openNote(PLAIN, {
      [`POST /hub/v1/handoffs/${PLAIN}/assistant`]: { status, body: { detail: 'No.', code } },
    });
    await userEvent.click(within(stateCard()).getByRole('button', { name: 'Envoyer à Sam' }));
    await waitFor(() => expect(toastText()).toContain(message));
    expect(within(document.querySelector('.toast-region') as HTMLElement).queryByRole('button', { name: 'Réessayer' })).toBeNull();
  });

  it('sends a note with no GitHub repo to Sam as a request, its body quoted', async () => {
    const { calls } = await openNote(SALON, {
      'POST /hub/v1/assistant/requests': { status: 202, body: fixtures.assistantRequest },
    });
    expect(within(stateCard()).queryByRole('button', { name: 'Envoyer à Sam' })).toBeNull();
    await userEvent.click(within(stateCard()).getByRole('button', { name: 'Envoyer à Sam…' }));
    const dialog = screen.getByRole('dialog', { name: 'Envoyer à Sam' });
    const message = within(dialog).getByRole('textbox', { name: 'Message à Sam' }) as HTMLTextAreaElement;
    const lines = message.value.split('\n');
    expect(lines.slice(0, 2)).toEqual([
      `Occupe-toi de ce handoff${NNBSP}: «${NNBSP}Idées pour le salon${NNBSP}»`,
      `Le handoff, tel qu’il est écrit${NNBSP}:`,
    ]);
    expect(lines.slice(2).every((line) => line === '>' || line.startsWith('> '))).toBe(true);
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ path: '/hub/v1/assistant/requests', body: { text: message.value } });
    expect(await screen.findByText('Envoyé à Sam')).toBeInTheDocument();
  });

  it('says when Sam is asked too often, with a retry', async () => {
    await openNote(SALON, { 'POST /hub/v1/assistant/requests': { status: 429, body: fixtures.errorRateLimited } });
    await userEvent.click(screen.getByRole('button', { name: 'Plus' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Envoyer à Sam…' }));
    await userEvent.click(within(screen.getByRole('dialog', { name: 'Envoyer à Sam' })).getByRole('button', { name: /Envoyer/ }));
    await waitFor(() => expect(toastText()).toContain('Échec de l’envoi · Trop de tentatives. Réessaie dans une minute.'));
    expect(within(document.querySelector('.toast-region') as HTMLElement).getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });

  it('offers no request to Sam on a note with a GitHub repo or one that runs by itself', async () => {
    await openNote(PLAIN);
    expect(screen.queryByRole('button', { name: 'Envoyer à Sam…' })).toBeNull();
    await userEvent.click(screen.getByRole('button', { name: 'Plus' }));
    expect(screen.queryByRole('menuitem', { name: 'Envoyer à Sam…' })).toBeNull();
  });

  it('offers to retry when the job could not start', async () => {
    await openNote(PLAIN, {
      [`POST /hub/v1/handoffs/${PLAIN}/assistant`]: { status: 502, body: { detail: 'GitHub is down.', code: 'upstream' } },
    });
    await userEvent.click(within(stateCard()).getByRole('button', { name: 'Envoyer à Sam' }));
    await waitFor(() => expect(toastText()).toContain('Échec de l’envoi'));
    expect(within(document.querySelector('.toast-region') as HTMLElement).getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });

  it('makes links live only in a signed note', async () => {
    const list = clone(fixtures.handoffs);
    const plain = list.handoffs.find((h) => h.id === PLAIN)!;
    plain.body += '\n\nSee [the spec](https://example.com/spec) and javascript:alert(1).';
    const signed = list.handoffs.find((h) => h.id === '2026-11-26-flaky-e2e')!;
    signed.body = '## Goal\nRead [the runbook](https://example.com/runbook).\n\n## Run on windows (2026-11-26 12:40)\nSee https://example.com/log';
    const { unmount } = open(`/handoff/${PLAIN}`, { 'GET /hub/v1/handoffs': { body: list } });
    await screen.findByRole('heading', { level: 2, name: plain.title });
    expect(screen.getByText('the spec')).not.toHaveAttribute('href');
    expect(screen.queryByRole('link', { name: 'the spec' })).toBeNull();
    unmount();

    open('/handoff/2026-11-26-flaky-e2e', { 'GET /hub/v1/handoffs': { body: list } });
    await screen.findByRole('heading', { level: 2, name: signed.title });
    expect(screen.getByRole('link', { name: 'the runbook' })).toHaveAttribute('href', 'https://example.com/runbook');
    // A computer's report quotes what it read: its links stay text.
    expect(screen.queryByRole('link', { name: 'https://example.com/log' })).toBeNull();
  });

  it('edits a plain note on top of its rev', async () => {
    const updated = clone(fixtures.handoffs.handoffs.find((h) => h.id === PLAIN)!);
    updated.title = 'Finir la revue des remboursements';
    const { calls } = await openNote(PLAIN, {
      [`PUT /hub/v1/handoffs/${PLAIN}`]: { body: { handoff: updated } },
    });
    await userEvent.click(screen.getByRole('button', { name: 'Modifier' }));
    const title = screen.getByLabelText('Titre');
    await userEvent.clear(title);
    await userEvent.type(title, 'Finir la revue des remboursements');
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByRole('heading', { level: 2, name: 'Finir la revue des remboursements' })).toBeInTheDocument();
    const put = writes(calls)[0]!;
    expect(put.headers.get('If-Match')).toBe('"ab4d854557d5e4074cb4068574c3d37643033e54"');
    expect(put.body).toMatchObject({ title: 'Finir la revue des remboursements' });
  });

  it('writes a new note, unsigned, after checking it', async () => {
    const { calls } = open('/handoff', { 'POST /hub/v1/handoffs': { status: 201, body: fixtures.handoffCreated } });
    await screen.findByRole('region', { name: /À toi/ });
    await userEvent.click(screen.getByRole('button', { name: 'Nouveau' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Handoff vers un ordinateur' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouveau handoff' });
    expect(dialog.textContent).toContain(`Écrit depuis l’app, non signé${NNBSP}: il ne s’exécute jamais seul.`);
    await userEvent.type(within(dialog).getByLabelText('Dépôt'), 'shop-api');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer le handoff' }));
    expect(within(dialog).getByText('Il faut un titre.')).toBeInTheDocument();
    expect(within(dialog).getByText('Le dépôt s’écrit propriétaire/nom.')).toBeInTheDocument();
    expect(within(dialog).getByText('Il faut un objectif.')).toBeInTheDocument();
    expect(within(dialog).getByText('Il faut au moins une prochaine étape.')).toBeInTheDocument();
    expect(writes(calls)).toHaveLength(0);

    await userEvent.type(within(dialog).getByLabelText('Titre'), 'Relire le module de paiement');
    await userEvent.click(within(dialog).getByRole('button', { name: 'contoso/shop-api' }));
    await userEvent.type(within(dialog).getByLabelText('Objectif'), 'Relire les remboursements partiels.');
    await userEvent.type(within(dialog).getByLabelText('Prochaines étapes'), 'Relire `partial.py`.');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer le handoff' }));
    await waitFor(() => expect(toastText()).toContain('Handoff créé'));
    expect(writes(calls)[0]!.body).toEqual({
      title: 'Relire le module de paiement',
      repo: 'contoso/shop-api',
      branch: null,
      goal: 'Relire les remboursements partiels.',
      where_it_stands: null,
      next_steps: 'Relire `partial.py`.',
      space: 'pro',
    });
    expect(await screen.findByRole('heading', { level: 2, name: 'Relire le module de paiement' })).toBeInTheDocument();
  });

  it('marks a note done with E', async () => {
    const { calls } = await openNote(PLAIN, {
      [`POST /hub/v1/handoffs/${PLAIN}/done`]: {
        body: { handoff: { ...clone(fixtures.handoffs.handoffs.find((h) => h.id === PLAIN)!), state: 'done', closed: '2026-11-26 15:35' } },
      },
    });
    await userEvent.keyboard('e');
    await waitFor(() => expect(toastText()).toContain('Handoff terminé'));
    expect(writes(calls)[0]!.path).toBe(`/hub/v1/handoffs/${PLAIN}/done`);
    expect(stateCard()).toHaveTextContent('Terminé');
  });

  it('puts a note back as it was when the hub refuses "Terminer", and says why in one line', async () => {
    const title = fixtures.handoffs.handoffs.find((h) => h.id === PLAIN)!.title;
    await openNote(PLAIN, {
      [`POST /hub/v1/handoffs/${PLAIN}/done`]: { status: 409, body: { detail: 'Runs by itself.', code: 'runs_by_itself' } },
    });
    const before = stateCard().textContent;
    await userEvent.keyboard('e');
    await waitFor(() => expect(toastText()).toContain(`${title}${NNBSP}: pas enregistré`));
    expect(toastText()).toContain('Ce handoff s’exécute seul');
    expect(stateCard().textContent).toBe(before);
  });

  it('asks before deleting a note that runs, then deletes behind "Annuler"', async () => {
    // Long enough that no runner reaches "Annuler" after the write has gone.
    undoWindow.ms = 60_000;
    const { calls } = await openNote('2026-11-26-upgrade-deps', {
      'DELETE /hub/v1/handoffs/2026-11-26-upgrade-deps': { status: 204 },
    });
    await userEvent.click(screen.getByRole('button', { name: 'Plus' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Supprimer le handoff' }));
    const alert = screen.getByRole('alertdialog', { name: `Supprimer le handoff${NNBSP}?` });
    expect(alert).toHaveTextContent('Ce handoff tourne (ou va tourner) sur windows.');
    await userEvent.click(within(alert).getByRole('button', { name: 'Supprimer quand même' }));
    expect(toastText()).toContain('Handoff supprimé');
    expect(screen.queryByRole('link', { name: /dépendances de test/ })).toBeNull();
    await userEvent.click(within(document.querySelector('.toast-region') as HTMLElement).getByRole('button', { name: 'Annuler' }));
    expect(screen.getByRole('link', { name: /dépendances de test/ })).toBeInTheDocument();
    expect(writes(calls)).toHaveLength(0);
  });
});

describe('the question a run asks', () => {
  it('is the last question of its last report, as plain text', () => {
    const body = '## Run on windows, 2026-11-26 15:05 · needs-you\n\n**Done.** Should I import the old ones? Or <b>skip</b> them?\n';
    expect(runQuestion(body)).toBe('Or <b>skip</b> them?');
  });
});
