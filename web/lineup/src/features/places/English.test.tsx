import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { ZoneTask } from '../../api/location';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
});

function open(routes: MockRoutes = {}) {
  signIn();
  inEnglish();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/location/zones': { body: fixtures.locationZones },
    'GET /hub/v1/location/tasks': { body: fixtures.locationTasks },
    'GET /hub/v1/location/settings': { body: fixtures.locationSettings },
    ...routes,
  });
  return { ...renderApp('/places'), calls };
}

const main = () => document.querySelector('main') as HTMLElement;
const french = (...bodies: unknown[]) =>
  frenchLeft(main(), dataStrings(fixtures.overview, fixtures.locationZones, fixtures.locationTasks, fixtures.locationSettings, ...bodies));
const region = (name: string) => screen.getByRole('region', { name }) as HTMLElement;
const task = (id: string) => fixtures.locationTasks.tasks.find((entry) => entry.id === id)!;

describe('Places in English', () => {
  it('lists every place with its tasks, where it comes from, and the positions setting', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Places' })).toBeInTheDocument();
    await screen.findByRole('heading', { name: 'Maison' });
    const home = region('Maison');
    expect(home.textContent).toContain('When I leave Maison');
    expect(home.textContent).toContain('Built into the assistant');
    expect(home.textContent).toMatch(/Your home, 200\sm radius\./);
    expect(region('Le Lac').textContent).toContain('When I arrive at Le Lac or Le Port');
    expect(within(region('Salle de sport')).getByRole('button', { name: 'Edit “Salle de sport”' })).toBeInTheDocument();
    expect(await screen.findByRole('combobox', { name: 'Keep the history' })).toHaveValue('3');
    expect(screen.getByRole('button', { name: 'Add a place' })).toBeEnabled();
    expect(french()).toEqual([]);
  });

  it('offers the lost-phone setting when the hub has it', async () => {
    const settings = fixtures.locationSettingsLostPhone;
    open({ 'GET /hub/v1/location/settings': { body: settings } });
    const picker = await screen.findByRole('combobox', { name: 'Lost phone' });
    expect(picker).toHaveValue('6');
    expect(within(picker).getByRole('option', { name: 'Never' })).toBeInTheDocument();
    expect(
      screen.getByText('With regular tracking on in the iPhone app, if the phone sends nothing for this long, the assistant tells you once with its last position.'),
    ).toBeInTheDocument();
    expect(french(settings)).toEqual([]);
  });

  it('asks before keeping fewer days', async () => {
    open();
    await userEvent.selectOptions(await screen.findByRole('combobox', { name: 'Keep the history' }), '1');
    expect(screen.getByRole('alertdialog', { name: 'Erase older positions?' })).toBeInTheDocument();
    expect(french()).toEqual([]);
  });

  it('opens a new place, then an app place with its delete question', async () => {
    open();
    await userEvent.click(await screen.findByRole('button', { name: 'Add a place' }));
    const added = screen.getByRole('dialog', { name: 'New place' });
    expect(within(added).getByRole('spinbutton', { name: 'Latitude' })).toHaveValue(48.8566);
    expect(within(added).getByText(/^In decimal degrees, as on a map/)).toBeInTheDocument();
    expect(french()).toEqual([]);
    await userEvent.click(within(added).getByRole('button', { name: 'Cancel' }));

    await userEvent.click(within(region('Salle de sport')).getByRole('button', { name: /Edit/ }));
    const dialog = screen.getByRole('dialog', { name: 'Edit the place' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Delete the place' }));
    expect(screen.getByRole('alertdialog', { name: 'Delete “Salle de sport”?' })).toBeInTheDocument();
    expect(french()).toEqual([]);
  });

  it('opens a task, runs it and says it started', async () => {
    const vent = task('2026-11-20-vent-au-lac');
    const started = { task: vent, started_at: '2026-11-26T14:35:00Z' };
    open({ 'POST /hub/v1/location/tasks/2026-11-20-vent-au-lac/run': { status: 202, body: started } });
    await screen.findByRole('heading', { name: 'Le Lac' });
    await userEvent.click(within(region('Le Lac')).getByRole('button', { name: /Vent au spot/ }));
    const dialog = screen.getByRole('dialog', { name: 'Edit the task' });
    expect(within(dialog).getByRole('radio', { name: 'On arriving' })).toBeChecked();
    expect(within(dialog).getByRole('textbox', { name: 'What the assistant does' })).toBeInTheDocument();
    expect(french(started)).toEqual([]);
    await userEvent.click(within(dialog).getByRole('button', { name: 'Run now' }));
    expect(await within(dialog).findByText('Started: the assistant replies in the chat.')).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Cancel' }));
    expect(screen.getByTestId('started').textContent).toBe('“Vent au spot” started: the assistant replies in the chat.');
    expect(french(started)).toEqual([]);
  });

  it('opens a new task on a place', async () => {
    open();
    await screen.findByRole('heading', { name: 'Salle de sport' });
    await userEvent.click(within(region('Salle de sport')).getByRole('button', { name: 'Add a task' }));
    const dialog = screen.getByRole('dialog', { name: 'New task' });
    expect(within(dialog).getByRole('checkbox', { name: 'Salle de sport' })).toBeChecked();
    expect(within(dialog).getByRole('button', { name: 'All spots' })).toBeInTheDocument();
    expect(french()).toEqual([]);
  });

  it('lists a task whose places are gone, and says why a change was refused', async () => {
    const lost: ZoneTask = { ...task('2026-11-20-vent-au-lac'), id: 'old', title: 'Ancien spot', zone: null, zones: [], zone_names: ['Ancien spot'] };
    const tasks = { tasks: [...fixtures.locationTasks.tasks, lost] };
    open({
      'GET /hub/v1/location/tasks': { body: tasks },
      'PUT /hub/v1/location/tasks/departure/enabled': { status: 503, body: { detail: 'Could not save.', code: 'storage' } },
    });
    expect(await screen.findByRole('heading', { name: 'Place not found' })).toBeInTheDocument();
    expect(french(tasks)).toEqual([]);
    await userEvent.click(within(region('Maison')).getByRole('switch', { name: 'Vérifier la maison' }));
    expect(await screen.findByText(/: not saved · The hub couldn’t keep the change\. Try again\./)).toBeInTheDocument();
  });

  it('says the places are off on the hub', async () => {
    const off = { detail: 'Off.', code: 'not_found' };
    open({ 'GET /hub/v1/location/zones': { status: 404, body: off } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Places aren’t set up on the hub.');
    expect(french(off)).toEqual([]);
  });
});
