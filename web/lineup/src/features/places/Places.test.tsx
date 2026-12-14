import { act, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { LocationZone, ZoneTask } from '../../api/location';
import { forgetStepUp } from '../../auth/passkey';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { b64url, decoded, fakeWebAuthn, notAllowed, type FakeWebAuthn } from '../../test/webauthn';
import { distanceText, keptChoices, lostPhoneChoices, zoneAt } from './placesModel';

const NBSP = ' ';

const NNBSP = ' ';

afterEach(() => {
  vi.unstubAllGlobals();
});

function open(routes: MockRoutes = {}, path = '/places') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/location/zones': { body: fixtures.locationZones },
    'GET /hub/v1/location/tasks': { body: fixtures.locationTasks },
    'GET /hub/v1/location/settings': { body: fixtures.locationSettings },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) =>
  calls.filter((call) => call.method !== 'GET').map((call) => [call.method, call.path, call.body]);
const region = (name: string) => screen.getByRole('region', { name }) as HTMLElement;
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const task = (id: string) => fixtures.locationTasks.tasks.find((entry) => entry.id === id)!;

describe('Lieux', () => {
  it('lists every place with the tasks waiting for it, and where each place comes from', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Lieux' })).toBeInTheDocument();
    await screen.findByRole('heading', { name: 'Maison' });

    const home = region('Maison');
    expect(home.textContent).toContain('Vérifier la maison');
    expect(home.textContent).toContain('Intégrée à l’assistant');
    expect(home.textContent).toContain('Arrosage');
    expect(home.textContent).toContain('Quand je pars de Maison');
    expect(home.textContent).toMatch(/Ta maison, rayon de 200\sm\./);
    // The departure check only has its switch; home is not edited here.
    expect(within(home).queryByRole('button', { name: /Vérifier la maison/ })).toBeNull();
    expect(within(home).queryByRole('button', { name: /Modifier/ })).toBeNull();
    expect(within(home).getByRole('switch', { name: 'Arrosage' })).toBeChecked();

    // A task of two places waits under each, saying both.
    for (const spot of ['Le Lac', 'Le Port']) {
      expect(region(spot).textContent).toContain('Quand j’arrive à Le Lac ou Le Port');
      expect(region(spot).textContent).toMatch(/Un spot de wing, rayon de 500\sm\./);
    }
    const gym = region('Salle de sport');
    expect(within(gym).getByRole('button', { name: `Modifier «${NNBSP}Salle de sport${NNBSP}»` })).toBeInTheDocument();
    expect(gym.textContent).toMatch(/Ajouté dans Lineup, rayon de 150\sm\./);
    expect(screen.getByRole('button', { name: 'Ajouter un lieu' })).toBeEnabled();
    expect(screen.queryByText('Lieu introuvable')).toBeNull();
  });

  it('on a hub without passkeys, never asks for the history, says where it opens, and keeps its duration', async () => {
    const { calls } = open();
    await screen.findByRole('heading', { name: 'Maison' });
    expect(screen.getByTestId('positions').textContent).toContain('Mes positions');
    expect(await screen.findByText('Elles s’ouvrent dans l’app Lineup sur iPhone ou Mac, derrière Face ID ou Touch ID.')).toBeInTheDocument();
    expect(await screen.findByRole('combobox', { name: 'Garder l’historique' })).toHaveValue('3');
    expect(screen.queryByRole('button', { name: 'Déverrouiller avec une clé d’accès' })).toBeNull();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/location/history'))).toBe(false);
  });

  it('asks before keeping fewer days, and not before keeping more', async () => {
    const { calls } = open({
      'PUT /hub/v1/location/settings': (init) => ({ body: { ...fixtures.locationSettings, ...JSON.parse(String(init.body)) } }),
    });
    const picker = await screen.findByRole('combobox', { name: 'Garder l’historique' });
    await userEvent.selectOptions(picker, '1');
    const confirm = screen.getByRole('alertdialog', { name: `Effacer les positions plus anciennes${NNBSP}?` });
    expect(writes(calls)).toEqual([]);
    await userEvent.click(within(confirm).getByRole('button', { name: 'Réduire et effacer' }));
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Garder l’historique' })).toHaveValue('1'));
    await userEvent.selectOptions(screen.getByRole('combobox', { name: 'Garder l’historique' }), '30');
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Garder l’historique' })).toHaveValue('30'));
    expect(screen.queryByRole('alertdialog')).toBeNull();
    expect(writes(calls)).toEqual([
      ['PUT', '/hub/v1/location/settings', { history_days: 1 }],
      ['PUT', '/hub/v1/location/settings', { history_days: 30 }],
    ]);
  });

  it('sets how long a silent phone waits before the assistant warns, on a hub that offers it', async () => {
    const { calls } = open({
      'GET /hub/v1/location/settings': { body: fixtures.locationSettingsLostPhone },
      'PUT /hub/v1/location/settings': (init) => ({ body: { ...fixtures.locationSettingsLostPhone, ...JSON.parse(String(init.body)) } }),
    });
    const picker = await screen.findByRole('combobox', { name: 'Téléphone perdu' });
    expect(picker).toHaveValue('6');
    expect(within(picker).getAllByRole('option').map((option) => option.textContent)).toEqual(
      ['Jamais', '3 h', '6 h', '12 h', '24 h', '48 h'].map((text) => text.replace(' ', NBSP)),
    );
    expect(
      screen.getByText('Avec le suivi régulier activé sur l’iPhone, si le téléphone n’envoie plus rien pendant ce temps, l’assistant te prévient une fois avec sa dernière position.'),
    ).toBeInTheDocument();
    await userEvent.selectOptions(picker, '0');
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Téléphone perdu' })).toHaveValue('0'));
    expect(screen.queryByRole('alertdialog')).toBeNull();
    expect(writes(calls)).toEqual([['PUT', '/hub/v1/location/settings', { lost_phone_hours: 0 }]]);
  });

  it('on an older hub, has no lost-phone setting', async () => {
    open();
    expect(await screen.findByRole('combobox', { name: 'Garder l’historique' })).toBeInTheDocument();
    expect(screen.queryByRole('combobox', { name: 'Téléphone perdu' })).toBeNull();
    expect(screen.queryByText(/Avec le suivi régulier/)).toBeNull();
  });

  it('turns a task off at once, and puts a switch back when the hub refuses it', async () => {
    const { calls } = open({
      'PUT /hub/v1/location/tasks/2026-11-24-arrosage/enabled': { body: { task: { ...task('2026-11-24-arrosage'), enabled: false } } },
      'PUT /hub/v1/location/tasks/departure/enabled': { status: 503, body: { detail: 'Could not save.', code: 'storage' } },
    });
    await screen.findByRole('heading', { name: 'Maison' });
    await userEvent.click(within(region('Maison')).getByRole('switch', { name: 'Arrosage' }));
    await waitFor(() => expect(within(region('Maison')).getByRole('switch', { name: 'Arrosage' })).not.toBeChecked());

    await userEvent.click(within(region('Maison')).getByRole('switch', { name: 'Vérifier la maison' }));
    await waitFor(() => expect(toastText()).toContain('Le hub n’a pas pu garder le changement.'));
    expect(within(region('Maison')).getByRole('switch', { name: 'Vérifier la maison' })).toBeChecked();
    expect(writes(calls)).toEqual([
      ['PUT', '/hub/v1/location/tasks/2026-11-24-arrosage/enabled', { enabled: false }],
      ['PUT', '/hub/v1/location/tasks/departure/enabled', { enabled: false }],
    ]);
  });

  it('adds a place where the first one is, with an idempotency key', async () => {
    let zones: LocationZone[] = clone(fixtures.locationZones.zones);
    const { calls } = open({
      'GET /hub/v1/location/zones': () => ({ body: { zones } }),
      'POST /hub/v1/location/zones': (init) => {
        const form = JSON.parse(String(init.body));
        const zone = { id: 'bureau', ...form, home: false, source: 'app', editable: true };
        zones = [...zones, zone];
        return { status: 201, body: { zone } };
      },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Ajouter un lieu' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouveau lieu' });
    expect(within(dialog).getByRole('spinbutton', { name: 'Latitude' })).toHaveValue(48.8566);
    expect(within(dialog).getByRole('button', { name: 'Enregistrer' })).toBeDisabled();
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Nom' }), 'Bureau');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));

    expect(await screen.findByRole('heading', { name: 'Bureau' })).toBeInTheDocument();
    expect(screen.queryByRole('dialog')).toBeNull();
    const post = calls.find((call) => call.method === 'POST')!;
    expect(post).toMatchObject({
      path: '/hub/v1/location/zones',
      body: { name: 'Bureau', latitude: 48.8566, longitude: 2.3522, radius_m: 200 },
    });
    expect(post.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('on an older hub, keeps the spots read-only and offers no spot to add', async () => {
    open();
    await screen.findByRole('heading', { name: 'Le Lac' });
    expect(within(region('Le Lac')).queryByRole('button', { name: /Modifier/ })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Ajouter un spot de vent' })).toBeNull();
    expect(screen.queryByText('Spots hors saison')).toBeNull();
  });

  describe('on a hub that edits the spots', () => {
    const wind = { kind: 'wind', directions: ['W'], min_knots: 12, max_knots: null, active_from: null, active_until: null, ridexp_id: '42' };
    const lake: LocationZone = { ...fixtures.locationZones.zones[1]!, editable: true, spot: wind };
    const bay: LocationZone = {
      id: 'la-baie',
      name: 'La Baie',
      latitude: 47.0,
      longitude: -2.0,
      radius_m: 500,
      home: false,
      source: 'spot',
      editable: true,
      in_season: false,
      spot: { kind: 'surf', facing: 'W', min_wave_m: 0.5, max_wave_m: 2.5, active_from: '2027-06-01', active_until: '2027-09-30' },
    };
    const zonesWithSpots = () => {
      const zones = clone(fixtures.locationZones.zones);
      zones[1] = lake;
      return { zones, spots: [{ ...lake, in_season: true }, bay] };
    };

    it('edits a wind spot’s directions and range', async () => {
      const { calls } = open({
        'GET /hub/v1/location/zones': { body: zonesWithSpots() },
        'PUT /hub/v1/location/zones/le-lac': (init) => ({ body: { zone: { ...lake, ...JSON.parse(String(init.body)) } } }),
      });
      await screen.findByRole('heading', { name: 'Le Lac' });
      await userEvent.click(within(region('Le Lac')).getByRole('button', { name: /Modifier/ }));
      const dialog = screen.getByRole('dialog', { name: 'Modifier le spot' });
      const spot = within(dialog).getByTestId('spot-settings');
      expect(within(spot).getByRole('checkbox', { name: 'O' })).toBeChecked();
      await userEvent.click(within(spot).getByRole('checkbox', { name: 'SO' }));
      await userEvent.type(within(spot).getByRole('spinbutton', { name: 'Vent maximum (nœuds)' }), '8');
      // A maximum under the minimum: said, and not sent.
      expect(within(dialog).getByRole('button', { name: 'Enregistrer' })).toBeDisabled();
      expect(within(spot).getByRole('alert').textContent).toBe(
        `Vérifie le spot${NNBSP}: le maximum au-dessus du minimum, la fin de saison après son début.`,
      );
      await userEvent.clear(within(spot).getByRole('spinbutton', { name: 'Vent maximum (nœuds)' }));
      await userEvent.type(within(spot).getByRole('spinbutton', { name: 'Vent maximum (nœuds)' }), '30');
      await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
      await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
      expect(writes(calls)).toEqual([
        [
          'PUT',
          '/hub/v1/location/zones/le-lac',
          {
            name: 'Le Lac',
            latitude: 45.8992,
            longitude: 6.1294,
            radius_m: 500,
            spot: { kind: 'wind', directions: ['SW', 'W'], min_knots: 12, max_knots: 30, active_from: null, active_until: null },
          },
        ],
      ]);
    });

    it('lists the spots out of season, and adds a surf spot', async () => {
      const { calls } = open({
        'GET /hub/v1/location/zones': { body: zonesWithSpots() },
        'POST /hub/v1/location/zones': (init) => ({ status: 201, body: { zone: { ...bay, id: 'la-plage', ...JSON.parse(String(init.body)) } } }),
      });
      const resting = await screen.findByTestId('spot-la-baie');
      expect(resting.textContent).toMatch(/La BaieUn spot de surf, rayon de 500\sm\./);
      expect(screen.getByText('Spots hors saison')).toBeInTheDocument();
      await userEvent.click(resting);
      expect(within(screen.getByRole('dialog', { name: 'Modifier le spot' })).getByRole('combobox', { name: 'La plage regarde vers' })).toHaveValue('W');
      await userEvent.click(screen.getByRole('button', { name: 'Annuler' }));

      await userEvent.click(screen.getByRole('button', { name: 'Ajouter un spot de surf' }));
      const dialog = screen.getByRole('dialog', { name: 'Nouveau spot de surf' });
      await userEvent.type(within(dialog).getByRole('textbox', { name: 'Nom' }), 'La Plage');
      await userEvent.selectOptions(within(dialog).getByRole('combobox', { name: 'La plage regarde vers' }), 'SW');
      await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
      await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
      const post = calls.find((call) => call.method === 'POST')!;
      expect(post.body).toEqual({
        name: 'La Plage',
        latitude: 48.8566,
        longitude: 2.3522,
        radius_m: 500,
        spot: { kind: 'surf', facing: 'SW', min_wave_m: 0.5, max_wave_m: 2.5, active_from: null, active_until: null },
      });
    });
  });

  it('says why a place was refused, and keeps the form open', async () => {
    open({ 'POST /hub/v1/location/zones': { status: 409, body: { detail: 'Taken.', code: 'name_taken' } } });
    await userEvent.click(await screen.findByRole('button', { name: 'Ajouter un lieu' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouveau lieu' });
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Nom' }), 'Maison');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('Un lieu porte déjà ce nom.');
  });

  it('deletes a place of the app after a question', async () => {
    const { calls } = open({ 'DELETE /hub/v1/location/zones/salle-de-sport': { status: 204 } });
    await screen.findByRole('heading', { name: 'Salle de sport' });
    await userEvent.click(within(region('Salle de sport')).getByRole('button', { name: /Modifier/ }));
    const dialog = screen.getByRole('dialog', { name: 'Modifier le lieu' });
    expect(within(dialog).getByRole('textbox', { name: 'Nom' })).toHaveValue('Salle de sport');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Supprimer le lieu' }));
    const confirm = screen.getByRole('alertdialog', { name: `Supprimer «${NNBSP}Salle de sport${NNBSP}»${NNBSP}?` });
    expect(confirm.textContent).toContain('Ses tâches sont supprimées avec lui.');
    await userEvent.click(within(confirm).getByRole('button', { name: 'Supprimer le lieu' }));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(writes(calls)).toEqual([['DELETE', '/hub/v1/location/zones/salle-de-sport', undefined]]);
  });

  it('runs a task now and says it started', async () => {
    const vent = task('2026-11-20-vent-au-lac');
    const { calls } = open({
      'POST /hub/v1/location/tasks/2026-11-20-vent-au-lac/run': { status: 202, body: { task: vent, started_at: '2026-11-26T14:35:00Z' } },
    });
    await screen.findByRole('heading', { name: 'Le Lac' });
    await userEvent.click(within(region('Le Lac')).getByRole('button', { name: /Vent au spot/ }));
    const dialog = screen.getByRole('dialog', { name: 'Modifier la tâche' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Lancer maintenant' }));
    expect(await within(dialog).findByText(/^Lancée\s: l’assistant répond dans le chat\.$/)).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Annuler' }));
    expect(screen.getByTestId('started').textContent).toBe(`«${NNBSP}Vent au spot${NNBSP}» lancée${NNBSP}: l’assistant répond dans le chat.`);
    expect(writes(calls)).toEqual([['POST', '/hub/v1/location/tasks/2026-11-20-vent-au-lac/run', undefined]]);
  });

  it('saves a task with its revision and its places in the list’s order, until kept', async () => {
    const arrosage = task('2026-11-24-arrosage');
    const { calls } = open({
      'PUT /hub/v1/location/tasks/2026-11-24-arrosage': (init) => ({ body: { task: { ...arrosage, ...JSON.parse(String(init.body)) } } }),
    });
    await screen.findByRole('heading', { name: 'Maison' });
    await userEvent.click(within(region('Maison')).getByRole('button', { name: /Arrosage/ }));
    const dialog = screen.getByRole('dialog', { name: 'Modifier la tâche' });
    expect(within(dialog).getByRole('radio', { name: 'En partant' })).toBeChecked();
    await userEvent.click(within(dialog).getByRole('radio', { name: 'En arrivant' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Tous les spots' }));
    expect(within(dialog).getByRole('button', { name: 'Tous les spots' })).toBeDisabled();
    await userEvent.click(within(dialog).getByRole('checkbox', { name: 'Maison' }));
    await userEvent.click(within(dialog).getByRole('switch', { name: 'Active' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    const put = calls.find((call) => call.method === 'PUT')!;
    expect(put.path).toBe('/hub/v1/location/tasks/2026-11-24-arrosage');
    expect(put.headers.get('If-Match')).toBe('"9e3a51f0c7d2"');
    expect(put.body).toEqual({
      zone: 'le-lac',
      zones: ['le-lac', 'le-port'],
      kind: 'enter',
      title: 'Arrosage',
      request: 'Dis-moi si l\'arrosage du jardin est resté ouvert.',
      until: '2027-03-31',
      enabled: false,
    });
  });

  it('adds a task to a place, ready once it has a title and a request', async () => {
    const { calls } = open({
      'POST /hub/v1/location/tasks': (init) => ({ status: 201, body: { task: { id: 'new', ...JSON.parse(String(init.body)) } } }),
    });
    await screen.findByRole('heading', { name: 'Salle de sport' });
    await userEvent.click(within(region('Salle de sport')).getByRole('button', { name: 'Ajouter une tâche' }));
    const dialog = screen.getByRole('dialog', { name: 'Nouvelle tâche' });
    expect(within(dialog).getByRole('checkbox', { name: 'Salle de sport' })).toBeChecked();
    expect(within(dialog).queryByRole('button', { name: 'Lancer maintenant' })).toBeNull();
    const save = within(dialog).getByRole('button', { name: 'Enregistrer' });
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Titre' }), 'Séance');
    expect(save).toBeDisabled();
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Ce que fait l’assistant' }), 'Donne-moi ma séance du jour.');
    await userEvent.click(save);
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(writes(calls)).toEqual([
      [
        'POST',
        '/hub/v1/location/tasks',
        {
          zone: 'salle-de-sport',
          zones: ['salle-de-sport'],
          kind: 'enter',
          title: 'Séance',
          request: 'Donne-moi ma séance du jour.',
          enabled: true,
        },
      ],
    ]);
  });

  it('lists a task whose places are gone under its own section', async () => {
    const lost: ZoneTask = { ...task('2026-11-20-vent-au-lac'), id: 'old', title: 'Ancien spot', zone: null, zones: [], zone_names: ['Ancien spot'] };
    open({ 'GET /hub/v1/location/tasks': { body: { tasks: [...fixtures.locationTasks.tasks, lost] } } });
    expect(await screen.findByRole('heading', { name: 'Lieu introuvable' })).toBeInTheDocument();
    expect(region('Lieu introuvable').textContent).toContain('Ancien spot');
  });

  it('disables adding a place at 20', async () => {
    const zones = Array.from({ length: 20 }, (_, n) => ({ ...fixtures.locationZones.zones[3]!, id: `p${n}`, name: `Lieu ${n}` }));
    open({ 'GET /hub/v1/location/zones': { body: { zones } } });
    expect(await screen.findByRole('button', { name: 'Ajouter un lieu' })).toBeDisabled();
  });

  it('says what failed and tries again', async () => {
    let fail = true;
    open({
      'GET /hub/v1/location/zones': () => (fail ? { status: 500, body: { detail: 'Boom.', code: 'internal' } } : { body: fixtures.locationZones }),
    });
    const alert = await screen.findByRole('alert');
    fail = false;
    await userEvent.click(within(alert).getByRole('button', { name: 'Réessayer' }));
    expect(await screen.findByRole('heading', { name: 'Maison' })).toBeInTheDocument();
    expect(screen.queryByRole('alert')).toBeNull();
  });

  it('is in the sidebar and the palette while the hub offers location, and nowhere otherwise', async () => {
    const { router } = open({}, '/today');
    const sidebar = screen.getByRole('complementary', { name: 'Barre latérale' });
    expect(within(sidebar).getByRole('link', { name: /Lieux/ })).toHaveAttribute('href', '/lineup/places');
    await userEvent.keyboard('{Control>}k{/Control}');
    await userEvent.type(within(screen.getByRole('dialog', { name: 'Palette de commandes' })).getByRole('textbox'), 'lieux');
    await userEvent.click(screen.getByRole('option', { name: /Aller à Lieux/ }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Lieux' })).toBeInTheDocument();
    expect(router.state.location.pathname).toBe('/lineup/places');
  });

  it('hides Lieux when the hub does not offer location', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['reminders', 'chat'] });
    const { calls } = open();
    expect(await screen.findByRole('heading', { name: /coupée sur ton hub/ })).toBeInTheDocument();
    const sidebar = screen.getByRole('complementary', { name: 'Barre latérale' });
    expect(within(sidebar).queryByRole('link', { name: /Lieux/ })).toBeNull();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/location'))).toBe(false);
  });
});

describe('« Mes positions » behind a passkey', () => {
  let webauthn: FakeWebAuthn;
  beforeEach(() => {
    webauthn = fakeWebAuthn();
  });
  afterEach(() => {
    webauthn.restore();
    forgetStepUp();
  });

  const passkey = {
    id: 'pk_1',
    device: fixtures.devicePair.device.id,
    device_name: 'PC',
    rp_id: 'lineup.example.com',
    backed_up: true,
    created_at: '2026-11-26T09:00:00Z',
    last_used_at: null,
  };
  const status = (extra: Record<string, unknown> = {}) => ({
    body: {
      client: 'web',
      trusted: true,
      available: true,
      reason: null,
      rp_id: 'lineup.example.com',
      enroll_until: null,
      passkeys: [passkey],
      step_up: false,
      ...extra,
    },
  });
  const day = new Date();
  day.setHours(9, 0, 0, 0);
  const at = (hours: number) => new Date(day.getTime() + hours * 3_600_000).toISOString();
  const page = {
    stays: [
      {
        start: at(4),
        end: at(5),
        latitude: 0.25,
        longitude: 0.02,
        accuracy_m: 65,
        count: 3,
        zone: null,
        address: { street: 'Rue de l’Exemple', town: 'Springfield' },
      },
      { start: at(0), end: at(3), latitude: 0.23, longitude: 0.02, accuracy_m: null, count: 212, zone: { id: 'bureau', name: 'Bureau' }, address: null },
    ],
    from: at(-72),
    to: at(6),
    next_to: null,
    retention_days: 3,
    pending: 0,
  };
  const assertionOptions = {
    body: {
      options: {
        challenge: b64url('challenge-2'),
        rpId: 'lineup.example.com',
        allowCredentials: [{ id: b64url('credential-1'), type: 'public-key' }],
        userVerification: 'required',
        timeout: 60000,
      },
    },
  };
  const unlockRoutes: MockRoutes = {
    'GET /hub/v1/passkeys/me': status(),
    'POST /hub/v1/passkeys/assertion-options': assertionOptions,
    'POST /hub/v1/passkeys/step-up': { body: { step_up: 'su_token', expires_at: '2026-11-26T09:05:00Z' } },
    'GET /hub/v1/location/history': { body: page },
  };
  const history = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.path.startsWith('/hub/v1/location/history'));

  it('opens the stays only after the passkey is checked, then locks them again', async () => {
    const { calls } = open(unlockRoutes);
    const unlock = await screen.findByRole('button', { name: 'Déverrouiller avec une clé d’accès' });
    expect(screen.getByTestId('positions').textContent).toContain('Elles s’ouvrent ici avec la clé d’accès de ce navigateur');
    expect(history(calls)).toEqual([]);

    await userEvent.click(unlock);
    const list = await within(screen.getByTestId('positions')).findByRole('list');
    expect(list.textContent).toContain('Rue de l’Exemple, Springfield');
    expect(screen.getByTestId('positions').textContent).toContain('Bureau');
    expect(screen.getByTestId('positions').textContent).toMatch(/212\sposition/);
    expect(screen.getByTestId('positions').textContent).toMatch(/à 65\sm près/);

    const options = webauthn.get.mock.calls[0]![0].publicKey;
    expect(decoded(options.challenge)).toBe('challenge-2');
    expect(decoded(options.allowCredentials[0].id)).toBe('credential-1');
    expect(options.userVerification).toBe('required');
    const check = calls.find((call) => call.path === '/hub/v1/passkeys/step-up')!;
    expect(check.body).toMatchObject({
      credential: { id: b64url('credential-1'), response: { signature: b64url('signature'), authenticatorData: b64url('auth-data') } },
    });
    const [read] = history(calls);
    expect(read!.headers.get('X-Hub-Step-Up')).toBe('su_token');
    expect(read!.headers.has('If-None-Match')).toBe(false);

    await userEvent.click(screen.getByRole('button', { name: 'Verrouiller' }));
    expect(screen.queryByText('Bureau')).toBeNull();
    expect(screen.getByRole('button', { name: 'Déverrouiller avec une clé d’accès' })).toBeInTheDocument();
  });

  it('shows the last known position with its place, age and battery, and a move with its distance', async () => {
    const recorded = new Date(Date.now() - 2 * 3_600_000 - 60_000).toISOString();
    const now = { location: { ...fixtures.locationNow.location, last: { ...fixtures.locationNow.location.last!, recorded_at: recorded } } };
    const move = {
      start: at(5),
      end: at(5.5),
      latitude: 0.26,
      longitude: 0.02,
      accuracy_m: 30,
      count: 9,
      zone: null,
      address: null,
      moving: true,
      distance_m: 2400,
      path: [
        [0.25, 0.02],
        [0.27, 0.02],
      ],
    };
    const { calls } = open({
      ...unlockRoutes,
      'GET /hub/v1/location/history': { body: { ...page, stays: [move, ...page.stays] } },
      'GET /hub/v1/location': { body: now },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Déverrouiller avec une clé d’accès' }));
    const last = await within(screen.getByTestId('positions')).findByTestId('last-position');
    expect(last.textContent).toContain('Dernière position connue');
    expect(last.textContent).toMatch(/Maison · il y a 2\sh · batterie 18\s%/);

    const moving = within(screen.getByTestId('positions')).getByText(/^En déplacement/);
    expect(moving.textContent).toMatch(/^En déplacement · 2,4\skm$/);
    const row = moving.closest('li')!;
    expect(row.textContent).not.toMatch(/9\sposition/);
    expect(screen.queryByText('Lieu pas encore nommé')).toBeNull();

    const read = calls.find((call) => call.path === '/hub/v1/location')!;
    expect(read.headers.get('X-Hub-Step-Up')).toBe('su_token');
    expect(read.headers.has('If-None-Match')).toBe(false);

    await userEvent.click(screen.getByRole('button', { name: 'Verrouiller' }));
    expect(screen.queryByTestId('last-position')).toBeNull();
  });

  it('on an older hub, shows the stays without a last position', async () => {
    open(unlockRoutes);
    await userEvent.click(await screen.findByRole('button', { name: 'Déverrouiller avec une clé d’accès' }));
    expect(await screen.findByText('Bureau')).toBeInTheDocument();
    expect(screen.queryByTestId('last-position')).toBeNull();
    expect(screen.queryByText('Dernière position connue')).toBeNull();
  });

  it('locks the stays as soon as the page is hidden', async () => {
    open(unlockRoutes);
    await userEvent.click(await screen.findByRole('button', { name: 'Déverrouiller avec une clé d’accès' }));
    expect(await screen.findByText('Bureau')).toBeInTheDocument();
    const visibility = vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden');
    act(() => {
      document.dispatchEvent(new Event('visibilitychange'));
    });
    expect(screen.queryByText('Bureau')).toBeNull();
    visibility.mockRestore();
  });

  it('says the passkey was not checked when the browser’s sheet is closed', async () => {
    webauthn.get.mockRejectedValueOnce(notAllowed());
    const { calls } = open(unlockRoutes);
    await userEvent.click(await screen.findByRole('button', { name: 'Déverrouiller avec une clé d’accès' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Clé d’accès non vérifiée.');
    expect(calls.some((call) => call.path === '/hub/v1/passkeys/step-up')).toBe(false);
    expect(history(calls)).toEqual([]);
  });

  it('without a passkey, says the history stays in the app', async () => {
    const { calls } = open({ 'GET /hub/v1/passkeys/me': status({ passkeys: [] }) });
    expect(
      await screen.findByText(/^Sans clé d’accès, l’historique des positions reste dans l’app\. Pour en créer une, appaire à nouveau ce navigateur/),
    ).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Déverrouiller avec une clé d’accès' })).toBeNull();
    expect(history(calls)).toEqual([]);
  });

  it('on a hub reached by an IP address, says the history needs a domain name', async () => {
    open({ 'GET /hub/v1/passkeys/me': status({ available: false, reason: 'needs_domain', rp_id: null }) });
    expect(await screen.findByText(/^L’historique des positions demande d’ouvrir Lineup par un nom de domaine ou un nom Tailscale/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Déverrouiller avec une clé d’accès' })).toBeNull();
  });

  it('in a browser without WebAuthn, says so', async () => {
    webauthn.restore();
    vi.stubGlobal('PublicKeyCredential', undefined);
    open({ 'GET /hub/v1/passkeys/me': status() });
    expect(await screen.findByText(/^Ce navigateur ne gère pas les clés d’accès/)).toBeInTheDocument();
  });
});

describe('the kept days', () => {
  it('lists the menu’s durations with the hub’s own', () => {
    expect(keptChoices(3)).toEqual([0, 1, 3, 7, 14, 30, 90, 180, 365]);
    expect(keptChoices(366)).toEqual([0, 1, 3, 7, 14, 30, 90, 180, 365, 366]);
    expect(keptChoices(5)).toContain(5);
  });

  it('lists the lost-phone hours with the hub’s own', () => {
    expect(lostPhoneChoices(6)).toEqual([0, 3, 6, 12, 24, 48]);
    expect(lostPhoneChoices(72)).toEqual([0, 3, 6, 12, 24, 48, 72]);
  });
});

describe('the positions’ words', () => {
  it('writes distances as the screen does', () => {
    expect(distanceText(843)).toBe(`840${NBSP}m`);
    expect(distanceText(2400)).toBe(`2,4${NBSP}km`);
    expect(distanceText(36_400)).toBe(`36${NBSP}km`);
  });

  it('finds the place a point lies in', () => {
    const zones = fixtures.locationZones.zones;
    expect(zoneAt(zones, 48.8571, 2.3518)?.name).toBe('Maison');
    expect(zoneAt(zones, 48.87, 2.3522)).toBeNull();
  });
});
