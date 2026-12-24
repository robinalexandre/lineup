import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { undoWindow } from '../../shared/staging';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, unreachable, type MockRoutes } from '../../test/renderApp';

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
    'GET /hub/v1/reminders': { body: fixtures.reminders },
    ...routes,
  });
  const view = renderApp(path);
  return { ...view, calls };
}

/** Waits for the list's rows, not only its title. */
async function loaded(title: string) {
  expect(await screen.findByRole('heading', { level: 1, name: title })).toBeInTheDocument();
  await screen.findAllByRole('checkbox');
}

const section = (name: RegExp | string) => screen.getByRole('region', { name });
/** The toast's text with its no-break spaces kept (getByText folds them). */
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const row = (title: string) => screen.getByRole('link', { name: new RegExp(title) }).closest('li')!;
const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');

describe('Rappels', () => {
  it('lists a space’s reminders by section, grouped, with Terminés folded', async () => {
    open('/reminder?space=perso');
    await loaded('Rappels Perso');
    const now = section(/Maintenant/);
    // Soonest first: `next` for a repeating one, else `on`.
    expect(within(now).getAllByRole('link').map((link) => link.querySelector('.row__title')?.textContent)).toEqual([
      'Appeler le comptable',
      'Prendre les vitamines',
      'Arroser les plantes',
    ]);
    expect(row('Prendre les vitamines').textContent).toContain(
      `à faire·chaque jour·prochain${NNBSP}: aujourd’hui 20${NBSP}h${NBSP}00`,
    );
    expect(row('Arroser les plantes').textContent).toContain('chaque lundi et jeudi');
    expect(row('Appeler le comptable').textContent).toContain(`aujourd’hui·9${NBSP}h${NBSP}00`);

    const later = section(/À venir/);
    expect(within(later).getByRole('heading', { level: 3, name: 'Maison' })).toBeInTheDocument();
    expect(within(later).getByRole('heading', { level: 3, name: 'Général' })).toBeInTheDocument();
    expect(row('Renouveler').textContent).toContain('jusqu’au 12 déc.');

    const expired = section(/Expirés/);
    expect(expired).toHaveTextContent('expiré le 20 nov.');
    expect(expired).toHaveTextContent('Les rappels expirés n’apparaissent nulle part ailleurs.');

    // Pro reminders stay in Pro.
    expect(screen.queryByText('Point mensuel Acme')).toBeNull();
    const past = section(/Terminés/);
    expect(within(past).queryAllByRole('link')).toHaveLength(0);
    await userEvent.click(within(past).getByRole('button', { name: /Terminés/ }));
    expect(within(past).getByRole('link', { name: /Envoyer le dossier à la banque/ })).toHaveTextContent('terminé le 24 nov.');
  });

  it('shows Pro with a repeating one done today and the computer badges', async () => {
    open('/reminder?space=pro');
    await loaded('Rappels Pro');
    const point = row('Préparer le point');
    expect(point.textContent).toContain('fait aujourd’hui');
    // Under its folder's group label, the row leaves its folder badge out.
    expect(screen.getByRole('heading', { level: 3, name: 'shop-api' })).toBeInTheDocument();
    expect(within(point).queryByLabelText('dossier shop-api')).toBeNull();
    expect(within(point).getByRole('checkbox')).toBeChecked();
    expect(within(point).getByRole('checkbox')).toBeDisabled();
    expect(screen.getByRole('heading', { level: 3, name: 'mac seulement' })).toBeInTheDocument();
    expect(screen.getByRole('heading', { level: 3, name: 'Acme' })).toBeInTheDocument();
    expect(document.querySelector('.reminders-footer')?.textContent).toBe(`Rappels et handoffs${NBSP}· il y a 5${NBSP}min`);
  });

  it('badges the folder and the computer of a row filed under another group', async () => {
    const list = clone(fixtures.reminders);
    for (const reminder of list.reminders) if (reminder.space === 'pro') reminder.group = 'Équipe';
    open('/reminder?space=pro', { 'GET /hub/v1/reminders': { body: list } });
    await loaded('Rappels Pro');
    expect(within(row('Préparer le point')).getByLabelText('dossier shop-api')).toBeInTheDocument();
    expect(within(row('Installer la mise à jour de Xcode')).getByLabelText('ordinateur mac')).toBeInTheDocument();
  });

  it('puts an open reminder’s main actions in the bottom bar on a phone', async () => {
    vi.spyOn(window, 'matchMedia').mockImplementation(
      (query: string) => ({ matches: true, media: query, addEventListener() {}, removeEventListener() {} }) as unknown as MediaQueryList,
    );
    open(`/reminder/${fixtures.reminders.reminders[0]!.id}`);
    const bar = await screen.findByRole('toolbar', { name: 'Actions du rappel' });
    expect(within(bar).getByRole('button', { name: 'Reporter' })).toBeInTheDocument();
    expect(document.querySelector('.detail-bar')).not.toBeNull();
    vi.mocked(window.matchMedia).mockRestore();
  });

  it('says when there is nothing, with a button to add one', async () => {
    open('/reminder?space=pro', { 'GET /hub/v1/reminders': { body: fixtures.remindersEmpty } });
    expect(await screen.findByText('Aucun rappel.')).toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: 'Nouveau rappel' }).length).toBeGreaterThan(0);
  });

  it('says it is offline when nothing is in memory', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    vi.mocked(fetch).mockImplementation(async (input) => {
      if (String(input).includes('/reminders')) throw new TypeError('Failed to fetch');
      return new Response(JSON.stringify(fixtures.overview), { status: 200, headers: { 'Content-Type': 'application/json' } });
    });
    renderApp('/reminder?space=perso');
    expect(await screen.findByText('Hors ligne, et rien en mémoire pour l’instant.')).toBeInTheDocument();
  });

  it('creates a reminder from the form', async () => {
    const created = clone(fixtures.reminderCreated);
    const { calls } = open('/reminder?space=perso', {
      'POST /hub/v1/reminders': { status: 201, body: created },
    });
    await loaded('Rappels Perso');
    await userEvent.click(screen.getByRole('button', { name: 'Nouveau' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Rappel' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouveau rappel' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(within(dialog).getByText('Il faut un titre.')).toBeInTheDocument();
    await userEvent.type(within(dialog).getByLabelText('Titre'), 'Rappeler le garage');
    await userEvent.click(within(dialog).getByRole('checkbox', { name: /Heure/ }));
    await userEvent.type(within(dialog).getByLabelText('Groupe'), 'Maison');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByText('Rappel créé')).toBeInTheDocument();
    const post = writes(calls)[0]!;
    expect(post.path).toBe('/hub/v1/reminders');
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
    expect(post.body).toEqual({
      title: 'Rappeler le garage',
      on: '2026-11-26 09:00',
      until: null,
      every: null,
      times: null,
      group: 'Maison',
      details: '',
      space: 'perso',
    });
    expect(await screen.findByRole('heading', { level: 2, name: 'Rappeler le garage' })).toBeInTheDocument();
  });

  it('adds one from the quick add line, read as "title day time"', async () => {
    const { calls } = open('/reminder?space=perso', {
      'POST /hub/v1/reminders': { status: 201, body: fixtures.reminderCreated },
    });
    await loaded('Rappels Perso');
    const field = screen.getByRole('textbox', { name: 'Ajouter un rappel' });
    await userEvent.type(field, 'rappeler le garage demain 10h');
    expect(field.closest('form')?.textContent).toContain(`Rappel · demain 10${NBSP}h${NBSP}00 · Rappeler le garage`);
    await userEvent.keyboard('{Enter}');
    await screen.findByText('Rappel créé');
    expect(writes(calls)[0]!.body).toMatchObject({ title: 'Rappeler le garage', on: '2026-11-27 10:00', space: 'perso' });
  });

  it('marks one done behind "Annuler", which takes it back, then sends it', async () => {
    const { calls } = open('/reminder?space=perso', {
      'POST /hub/v1/reminders/2026-11-20-appeler-le-comptable/done': {
        body: { reminder: { ...clone(fixtures.reminders.reminders[2]!), state: 'past', closed: '2026-11-26 15:35' } },
      },
    });
    await loaded('Rappels Perso');
    // The undo window runs on the test's clock: on a slow runner a real one could lapse before
    // "Annuler" is clicked and send the write.
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    fireEvent.click(within(row('Appeler le comptable')).getByRole('checkbox'));
    expect(within(section(/Maintenant/)).queryByText('Appeler le comptable')).toBeNull();
    fireEvent.click(within(screen.getByText('Rappel terminé').closest('.toast')!).getByRole('button', { name: 'Annuler' }));
    expect(within(section(/Maintenant/)).getByText('Appeler le comptable')).toBeInTheDocument();
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms * 2));
    expect(writes(calls)).toHaveLength(0);

    fireEvent.click(within(row('Appeler le comptable')).getByRole('checkbox'));
    expect(writes(calls)).toHaveLength(0);
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms));
    vi.useFakeTimers({ toFake: ['Date'], now: NOW });
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({
      method: 'POST',
      path: '/hub/v1/reminders/2026-11-20-appeler-le-comptable/done',
      body: { stop: false },
    });
  });

  it('marks the focused row done with E and takes it back with Ctrl+Z', async () => {
    const { calls } = open('/reminder?space=perso');
    await loaded('Rappels Perso');
    await userEvent.keyboard('jj');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/reminder/2026-11-01-vitamines');
    // The undo window runs on the test's clock: on a slow runner a real one could lapse before Ctrl+Z.
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    fireEvent.keyDown(document.activeElement!, { key: 'e' });
    expect(row('Prendre les vitamines').textContent).toContain('fait aujourd’hui');
    fireEvent.keyDown(document.activeElement!, { key: 'z', ctrlKey: true });
    expect(row('Prendre les vitamines').textContent).not.toContain('fait aujourd’hui');
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms * 2));
    expect(writes(calls)).toHaveLength(0);
  });

  it('snoozes the open reminder to tomorrow at its own time', async () => {
    const { calls } = open('/reminder/2026-11-20-appeler-le-comptable', {
      'POST /hub/v1/reminders/2026-11-20-appeler-le-comptable/snooze': {
        body: { reminder: { ...clone(fixtures.reminders.reminders[2]!), state: 'later', on: '2026-11-27 09:00' } },
      },
    });
    expect(await screen.findByRole('heading', { level: 2, name: 'Appeler le comptable' })).toBeInTheDocument();
    await userEvent.keyboard('s');
    const dialog = screen.getByRole('dialog', { name: 'Reporter' });
    expect(within(dialog).getByRole('button', { name: /Lundi prochain/ }).textContent).toContain(
      `lundi 30 novembre 9${NBSP}h${NBSP}00`,
    );
    await userEvent.click(within(dialog).getByRole('button', { name: /Demain/ }));
    expect(toastText()).toContain(`Reporté${NNBSP}: demain 9${NBSP}h${NBSP}00`);
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ body: { on: '2026-11-27 09:00' } });
  });

  it('opens a deep link on its reminder, with its details and filing', async () => {
    open('/reminder/2026-11-02-point-equipe');
    const detail = (await screen.findByRole('heading', { level: 2, name: /Préparer le point/ })).closest('article')!;
    expect(detail).toHaveTextContent('Relire les PR de la veille avant le point.');
    expect(detail).toHaveTextContent('dev/shop-api');
    expect(detail).toHaveTextContent('Se change sur un ordinateur.');
    expect(within(detail).queryByRole('button', { name: 'Fait pour aujourd’hui' })).toBeNull();
    expect(within(detail).getByRole('button', { name: 'Déplacer vers Perso' })).toBeInTheDocument();
    // The list beside it is the reminder's space.
    expect(screen.getByRole('heading', { level: 1, name: 'Rappels Pro' })).toBeInTheDocument();
  });

  it('moves a reminder at once, keeps the move waiting offline, and sends it once back online', async () => {
    const reminder = fixtures.reminders.reminders.find((r) => r.id === '2026-11-02-point-equipe')!;
    const { calls } = open('/reminder/2026-11-02-point-equipe', {
      'PUT /hub/v1/reminders/2026-11-02-point-equipe': { body: { reminder: { ...reminder, space: 'perso', rev: 'r2' } } },
    });
    const network = unreachable((method) => method === 'PUT');
    const detail = (await screen.findByRole('heading', { level: 2, name: /Préparer le point/ })).closest('article')!;
    await userEvent.click(within(detail).getByRole('button', { name: 'Déplacer vers Perso' }));
    await waitFor(() => expect(toastText()).toContain('en attente d’envoi'));
    expect(within(detail).getByRole('button', { name: 'Déplacer vers Pro' })).toBeInTheDocument();
    expect(screen.getByText('1 envoi en attente')).toBeInTheDocument();
    expect(writes(calls)).toEqual([]);

    network.back();
    act(() => void window.dispatchEvent(new Event('online')));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ method: 'PUT', path: '/hub/v1/reminders/2026-11-02-point-equipe', body: { space: 'perso' } });
    expect(writes(calls)[0]!.headers.get('If-Match')).toBe(`"${reminder.rev}"`);
    await waitFor(() => expect(screen.queryByText('1 envoi en attente')).toBeNull());
  });

  it('puts a moved reminder back when the hub says it changed elsewhere', async () => {
    open('/reminder/2026-11-02-point-equipe', {
      'PUT /hub/v1/reminders/2026-11-02-point-equipe': { status: 412, body: { code: 'changed_elsewhere', detail: 'Changed.' } },
    });
    const detail = (await screen.findByRole('heading', { level: 2, name: /Préparer le point/ })).closest('article')!;
    await userEvent.click(within(detail).getByRole('button', { name: 'Déplacer vers Perso' }));
    await waitFor(() => expect(toastText()).toContain('pas enregistré'));
    expect(within(detail).getByRole('button', { name: 'Déplacer vers Perso' })).toBeInTheDocument();
    expect(screen.queryByText('1 envoi en attente')).toBeNull();
  });

  it('sends a reminder to Sam as a request it reads as data', async () => {
    const { calls } = open('/reminder/2026-11-20-appeler-le-comptable', {
      'POST /hub/v1/assistant/requests': { status: 202, body: fixtures.assistantRequest },
    });
    await screen.findByRole('heading', { level: 2, name: 'Appeler le comptable' });
    await userEvent.click(screen.getByRole('button', { name: 'Envoyer à Sam…' }));
    const dialog = screen.getByRole('dialog', { name: 'Envoyer à Sam' });
    const message = within(dialog).getByRole('textbox', { name: 'Message à Sam' });
    expect(message).toHaveValue(
      [
        `Occupe-toi de ce rappel${NNBSP}: «${NNBSP}Appeler le comptable${NNBSP}»`,
        `Quand${NNBSP}: jeudi 26 novembre à 9${NBSP}h${NBSP}00`,
        `Le rappel, tel qu’il est écrit${NNBSP}:`,
        "> Le bilan de l'année et la TVA de novembre.",
      ].join('\n'),
    );
    expect(dialog).not.toHaveTextContent('raccourci');
    await userEvent.type(message, '{End}{Enter}Avant vendredi.');
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));

    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    const [post] = writes(calls);
    expect(post!.path).toBe('/hub/v1/assistant/requests');
    expect(Object.keys(post!.body as object)).toEqual(['text']);
    expect((post!.body as { text: string }).text.endsWith('novembre.\nAvant vendredi.')).toBe(true);
    expect(post!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(await screen.findByText('Envoyé à Sam')).toBeInTheDocument();
    expect(screen.queryByRole('dialog', { name: 'Envoyer à Sam' })).toBeNull();
  });

  it('says when Sam has no chat, without a retry, and keeps the message', async () => {
    open('/reminder/2026-11-01-vitamines', { 'POST /hub/v1/assistant/requests': { status: 503, body: fixtures.errorDisabled } });
    await screen.findByRole('heading', { level: 2, name: 'Prendre les vitamines' });
    await userEvent.click(screen.getByRole('button', { name: 'Envoyer à Sam…' }));
    const dialog = screen.getByRole('dialog', { name: 'Envoyer à Sam' });
    await userEvent.click(within(dialog).getByRole('button', { name: /Envoyer/ }));
    await waitFor(() => expect(toastText()).toContain(`Aucun chat n’est branché sur le serveur${NNBSP}: Sam ne peut pas répondre.`));
    expect(screen.queryByRole('button', { name: 'Réessayer' })).toBeNull();
    expect(screen.getByRole('dialog', { name: 'Envoyer à Sam' })).toBeInTheDocument();
  });

  it('cuts long details to fit, and says so in the sheet', async () => {
    const list = clone(fixtures.reminders);
    list.reminders[2]!.details = Array.from({ length: 100 }, (_, i) => `Point ${i}${'.'.repeat(30)}`).join('\n');
    open('/reminder/2026-11-20-appeler-le-comptable', { 'GET /hub/v1/reminders': { body: list } });
    await screen.findByRole('heading', { level: 2, name: 'Appeler le comptable' });
    await userEvent.click(screen.getByRole('button', { name: 'Envoyer à Sam…' }));
    const dialog = screen.getByRole('dialog', { name: 'Envoyer à Sam' });
    const value = (within(dialog).getByRole('textbox', { name: 'Message à Sam' }) as HTMLTextAreaElement).value;
    expect(value.length).toBeLessThanOrEqual(2000);
    expect(value.endsWith('\n> […]')).toBe(true);
    expect(dialog.textContent).toContain(`Le texte du rappel a été raccourci pour tenir en 2${NNBSP}000 caractères.`);
  });

  it('offers no "Envoyer à Sam…" on a reminder already done', async () => {
    open('/reminder/2026-11-18-dossier-banque');
    await screen.findByRole('heading', { level: 2, name: 'Envoyer le dossier à la banque' });
    expect(screen.queryByRole('button', { name: 'Envoyer à Sam…' })).toBeNull();
  });

  it('asks before stopping a repeating reminder for good', async () => {
    const { calls } = open('/reminder/2026-11-01-vitamines', {
      'POST /hub/v1/reminders/2026-11-01-vitamines/done': {
        body: { reminder: { ...clone(fixtures.reminders.reminders[0]!), state: 'past', closed: '2026-11-26 15:35' } },
      },
    });
    await screen.findByRole('heading', { level: 2, name: 'Prendre les vitamines' });
    await userEvent.click(screen.getByRole('button', { name: 'Arrêter ce rappel' }));
    const alert = screen.getByRole('alertdialog', { name: `Arrêter ce rappel pour de bon${NNBSP}?` });
    await userEvent.click(within(alert).getByRole('button', { name: 'Arrêter ce rappel' }));
    expect(await screen.findByText('Rappel arrêté')).toBeInTheDocument();
    expect(writes(calls)[0]).toMatchObject({ body: { stop: true } });
  });

  it('keeps the draft beside the latest version after a 412', async () => {
    const { calls } = open('/reminder/2026-11-20-appeler-le-comptable', {
      'PUT /hub/v1/reminders/2026-11-20-appeler-le-comptable': { status: 412, body: fixtures.errorChangedElsewhere },
    });
    await screen.findByRole('heading', { level: 2, name: 'Appeler le comptable' });
    await userEvent.click(screen.getByRole('button', { name: 'Modifier' }));
    const dialog = screen.getByRole('dialog', { name: 'Modifier le rappel' });
    const title = within(dialog).getByLabelText('Titre');
    await userEvent.clear(title);
    await userEvent.type(title, 'Appeler la comptable');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(await within(dialog).findByText('Modifié ailleurs entre-temps. Voici la dernière version.')).toBeInTheDocument();
    expect(writes(calls)[0]!.headers.get('If-Match')).toBe('"fd0070ef9b20392cd2cdd83ea53acb173390fc03"');
    expect(within(dialog).getByLabelText('Titre')).toHaveValue('Appeler le comptable');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Reprendre titre' }));
    expect(within(dialog).getByLabelText('Titre')).toHaveValue('Appeler la comptable');
  });
});
