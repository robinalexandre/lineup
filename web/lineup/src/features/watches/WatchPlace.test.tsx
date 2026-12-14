import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { WatchPlace } from '../../api/watches';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { aboutStore } from '../../shared/assistant';
import { draftOf, emptyDraft, inputOf, radiusSteps, radiusText } from './watchesModel';

const PLACES: WatchPlace[] = [
  { id: 'home', name: 'Maison', latitude: 48.8584, longitude: 2.2945, home: true },
  { id: 'office', name: 'Bureau', latitude: 48.8606, longitude: 2.3376, home: false },
];
const bike = fixtures.watchBike.watch;

afterEach(() => vi.unstubAllGlobals());

function open(path = '/watches', routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/watches': { body: { ...fixtures.watches, places: PLACES } },
    [`GET /hub/v1/watches/${bike.id}`]: { body: fixtures.watchBike },
    [`POST /hub/v1/watches/${bike.id}/seen`]: { body: { watch: fixtures.watches.watches[0] } },
    'POST /hub/v1/watches': { status: 201, body: fixtures.watchBike },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method === 'POST' && call.path === '/hub/v1/watches');

async function newWatch(query: string) {
  await screen.findByText(fixtures.watches.watches[0]!.name);
  await userEvent.click(screen.getByRole('button', { name: 'Nouvelle veille' }));
  const dialog = await screen.findByRole('dialog');
  await userEvent.type(within(dialog).getByPlaceholderText('Ce que tu cherches'), query);
  return dialog;
}

describe('the watch’s place', () => {
  it('is picked among the user’s places and sent with its point', async () => {
    const { calls } = open();
    const dialog = await newWatch('box à louer');
    await userEvent.selectOptions(within(dialog).getByLabelText('Lieu'), 'Maison');
    const radius = within(dialog).getByLabelText('Rayon');
    expect(radius).toHaveValue('5000');
    // An older hub keeps whole kilometres: no step under one.
    expect(within(radius).queryByRole('option', { name: '500 m' })).toBeNull();
    expect(dialog.textContent).toContain('marquée « lieu inconnu »');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer' }));
    await waitFor(() => expect(posted(calls)).toHaveLength(1));
    expect(posted(calls)[0]!.body).toMatchObject({
      criteria: { place: 'Maison', latitude: 48.8584, longitude: 2.2945, place_id: 'home', radius_km: 5 },
    });
  });

  it('is a point typed by its coordinates, checked before asking the hub', async () => {
    const { calls } = open();
    const dialog = await newWatch('canapé');
    await userEvent.selectOptions(within(dialog).getByLabelText('Lieu'), 'Un point précis');
    const latitude = within(dialog).getByLabelText('Latitude');
    expect(latitude).toHaveValue(48.8584); // starts at home
    await userEvent.clear(latitude);
    await userEvent.type(latitude, '95');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('La latitude va de −90 à 90');
    await userEvent.clear(latitude);
    await userEvent.type(latitude, '45.764');
    await userEvent.type(within(dialog).getByLabelText('Nom du lieu'), 'Lyon centre');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer' }));
    await waitFor(() => expect(posted(calls)).toHaveLength(1));
    expect(posted(calls)[0]!.body).toMatchObject({
      criteria: { place: 'Lyon centre', latitude: 45.764, longitude: 2.2945, radius_km: 5 },
    });
  });

  it('keeps an older watch’s words, and an older hub gets words only', () => {
    const older = clone(bike);
    older.criteria = { ...older.criteria, place: 'À côté de mon domicile', radius_km: 1 };
    delete older.criteria.latitude;
    const draft = draftOf(older, fixtures.watches.sites, PLACES);
    expect(draft.placeChoice).toBe('words');
    const kept = inputOf(draft, fixtures.watches.sites, PLACES);
    expect(kept).toMatchObject({ input: { criteria: { place: 'À côté de mon domicile', radius_km: 1 } } });
    expect('input' in kept && 'latitude' in kept.input.criteria).toBe(false);
    // An older hub has no places: the place stays the words typed.
    const words = inputOf({ ...emptyDraft(), query: 'box', place: 'Lyon', radius: '10000', placeChoice: 'place:home' }, [], null);
    expect(words).toMatchObject({ input: { criteria: { place: 'Lyon', radius_km: 10 } } });
    expect('input' in words && 'latitude' in words.input.criteria).toBe(false);
  });

  it('takes a radius under a kilometre where the hub keeps metres', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: ['watches', 'watches_radius_m'] });
    const { calls } = open();
    const dialog = await newWatch('box fermé');
    await userEvent.selectOptions(within(dialog).getByLabelText('Lieu'), 'Maison');
    await userEvent.selectOptions(within(dialog).getByLabelText('Rayon'), '500 m');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer' }));
    await waitFor(() => expect(posted(calls)).toHaveLength(1));
    const criteria = (posted(calls)[0]!.body as { criteria: Record<string, unknown> }).criteria;
    expect(criteria).toMatchObject({ place_id: 'home', radius_m: 500 });
    expect('radius_km' in criteria).toBe(false);
  });

  it('steps by 100 m, then 1 km, then 5 and 10 km, keeping a value of its own', () => {
    const steps = radiusSteps(true, 7300);
    expect(steps.slice(0, 10)).toEqual([100, 200, 300, 400, 500, 600, 700, 800, 900, 1000]);
    expect(steps).toContain(20000);
    expect(steps.filter((m) => m > 20000)).toEqual([25000, 30000, 35000, 40000, 45000, 50000, 60000, 70000, 80000, 90000, 100000]);
    expect(steps).toContain(7300);
    expect(radiusSteps(false)[0]).toBe(1000);
    expect([radiusText(500), radiusText(2000), radiusText(7300)]).toEqual(['500 m', '2 km', '7,3 km']);
    // An older hub gets whole kilometres, rounded up.
    const older = inputOf({ ...emptyDraft(), query: 'box', place: 'Lyon', radius: '7300', placeChoice: 'words' }, [], PLACES);
    expect(older).toMatchObject({ input: { criteria: { radius_km: 8 } } });
    const newer = inputOf({ ...emptyDraft(), query: 'box', place: 'Lyon', radius: '7300', placeChoice: 'words' }, [], PLACES, true);
    expect(newer).toMatchObject({ input: { criteria: { radius_m: 7300 } } });
  });

  it('reads a watch’s metres, or the kilometres of an older hub', () => {
    const near = clone(bike);
    near.criteria = { ...near.criteria, place: 'Maison', radius_km: 1, radius_m: 500 };
    expect(draftOf(near, fixtures.watches.sites, PLACES).radius).toBe('500');
    near.criteria = { ...near.criteria, radius_km: 3 };
    delete near.criteria.radius_m;
    expect(draftOf(near, fixtures.watches.sites, PLACES).radius).toBe('3000');
  });

  it('opens a watch kept on one of the user’s places on that shortcut', () => {
    const near = clone(bike);
    near.criteria = { ...near.criteria, place: 'Bureau', latitude: 48.8606, longitude: 2.3376, place_id: 'office', area: '75001 Paris' };
    expect(draftOf(near, fixtures.watches.sites, PLACES)).toMatchObject({ placeChoice: 'place:office', area: '75001 Paris' });
    expect(draftOf(near, fixtures.watches.sites, []).placeChoice).toBe('point');
  });

  it('shows an offer’s distance, and one whose place is unknown, marked', async () => {
    const detail = clone(fixtures.watchBike);
    const [first, second] = detail.watch.groups[0]!.offers.length > 1 ? detail.watch.groups[0]!.offers : [detail.watch.groups[0]!.offers[0], detail.watch.groups[1]!.offers[0]];
    first!.distance_km = 3.2;
    second!.place_unknown = true;
    open(`/watch/${bike.id}`, { [`GET /hub/v1/watches/${bike.id}`]: { body: detail } });
    expect(await screen.findByTestId(`offer-${first!.id}`)).toHaveTextContent('à 3,2 km');
    expect(screen.getByTestId(`offer-${second!.id}`)).toHaveTextContent('Lieu inconnu');
    expect(screen.getAllByText('Lieu inconnu')).toHaveLength(1);
  });
});
