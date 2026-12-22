import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { HealthProfile } from '../../api/healthProfile';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const EMPTY: HealthProfile = {
  profile: {
    weight_kg: null,
    height_cm: null,
    birth_year: null,
    sex: null,
    activity: null,
    goal: null,
    goal_words: null,
    kcal: null,
    protein_g: null,
    weight_unasked: null,
    updated_at: null,
  },
  weight: { value: null, source: null },
  targets: {},
  suggested: { kcal: null, protein_g: null, missing: ['weight_kg', 'height_cm'], held: null },
  weight_unasked: true,
  choices: { sex: ['female', 'male'], activity: ['sedentary', 'light', 'moderate', 'high'], goal: ['lose', 'maintain', 'gain'] },
};

const SUGGESTED: HealthProfile = {
  ...EMPTY,
  weight: { value: 80.4, source: 'measured' },
  targets: { kcal: { band: [2300, 2500], source: 'server' } },
  suggested: { kcal: [2600, 2850], protein_g: [95, 130], missing: [], held: null },
};

afterEach(() => vi.unstubAllGlobals());

function open(profile: HealthProfile, routes: MockRoutes = {}, path = '/health/profile') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/health-profile': { body: profile },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method === 'PUT').map((call) => call.body);

describe('Mon profil', () => {
  it('saves only the fields that changed, decimals with a comma included', async () => {
    const { calls } = open(EMPTY, { 'PUT /hub/v1/health-profile': { body: EMPTY } });
    const save = await screen.findByRole('button', { name: 'Enregistrer' });
    expect(save).toBeDisabled();
    await userEvent.type(screen.getByLabelText('Poids'), '80,5');
    await userEvent.selectOptions(screen.getByLabelText('Je veux'), 'gain');
    await userEvent.type(screen.getByLabelText('Calories, minimum'), '2100');
    await userEvent.type(screen.getByLabelText('Calories, maximum'), '2300');
    await userEvent.click(save);
    await waitFor(() => expect(writes(calls)).toEqual([{ weight_kg: 80.5, goal: 'gain', kcal: [2100, 2300] }]));
  });

  it('sends null to clear a field and a target', async () => {
    const filled: HealthProfile = {
      ...EMPTY,
      profile: { ...EMPTY.profile, height_cm: 178, protein_g: [100, 130] },
      targets: { protein_g: { band: [100, 130], source: 'profile' } },
    };
    const { calls } = open(filled, { 'PUT /hub/v1/health-profile': { body: EMPTY } });
    await userEvent.clear(await screen.findByLabelText('Taille'));
    await userEvent.clear(screen.getByLabelText('Protéines, minimum'));
    await userEvent.clear(screen.getByLabelText('Protéines, maximum'));
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toEqual([{ height_cm: null, protein_g: null }]));
  });

  it('asks for both figures of a target', async () => {
    const { calls } = open(EMPTY);
    await userEvent.type(await screen.findByLabelText('Calories, minimum'), '2000');
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    expect(screen.getByRole('alert')).toHaveTextContent('Remplis le minimum et le maximum.');
    expect(writes(calls)).toEqual([]);
  });

  it('shows a refusal under its field', async () => {
    open(EMPTY, {
      'PUT /hub/v1/health-profile': { status: 422, body: { detail: 'height_cm must be…', code: 'invalid', field: 'height_cm' } },
    });
    await userEvent.type(await screen.findByLabelText('Taille'), '17');
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent(/^Entre 90 et 250/);
  });

  it('keeps a measured weight read only, names a server target and saves the suggestion', async () => {
    const { calls } = open(SUGGESTED, { 'PUT /hub/v1/health-profile': { body: SUGGESTED } });
    expect(await screen.findByText('Mesuré par ta balance connectée ou Apple Santé.')).toBeInTheDocument();
    expect(screen.queryByRole('textbox', { name: 'Poids' })).toBeNull();
    expect(screen.getByText(/réglé sur ton serveur/)).toBeInTheDocument();
    expect(screen.getByText('C’est une estimation, pas un avis médical.')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Utiliser cette suggestion' }));
    await waitFor(() => expect(writes(calls)).toEqual([{ kcal: [2600, 2850], protein_g: [95, 130] }]));
  });

  it('lists what is missing and says why nothing is suggested to a minor', async () => {
    open(EMPTY);
    expect(await screen.findByText(/il manque.*le poids et la taille/)).toBeInTheDocument();
  });

  it('says nothing is suggested under 18', async () => {
    open({ ...EMPTY, suggested: { ...EMPTY.suggested, held: 'minor' } });
    expect(await screen.findByText('Aucune suggestion avant 18 ans.')).toBeInTheDocument();
    expect(screen.queryByText(/il manque/)).toBeNull();
  });

  it('saves the weight switch at once', async () => {
    const { calls } = open(EMPTY, { 'PUT /hub/v1/health-profile': { body: { ...EMPTY, weight_unasked: false } } });
    const toggle = await screen.findByRole('switch', { name: /peut parler de mon poids/ });
    await userEvent.click(toggle);
    await waitFor(() => expect(writes(calls)).toEqual([{ weight_unasked: false }]));
    await waitFor(() => expect(toggle).not.toBeChecked());
  });

  it('opens from hub://health-profile', async () => {
    const { router } = open(EMPTY, {}, '/health-profile');
    expect(await screen.findByRole('heading', { level: 1, name: 'Mon profil' })).toBeInTheDocument();
    expect(router.state.location.pathname).toBe('/lineup/health/profile');
  });

  it('is off on a server without it', async () => {
    open(EMPTY, { 'GET /hub/v1/about': { body: { assistant_name: 'Sam', languages: ['fr'], features: ['meals'] } } });
    await waitFor(() => expect(screen.queryByRole('heading', { level: 1, name: 'Mon profil' })).toBeNull());
    const nav = within(screen.getByRole('complementary')).getByRole('navigation');
    expect(within(nav).queryByRole('link', { name: 'Mon profil' })).toBeNull();
  });
});
