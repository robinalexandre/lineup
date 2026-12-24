import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { NeedsYouSettings } from '../../api/needsYou';
import type { AttentionItem, Overview } from '../../api/overview';
import { aboutStore } from '../../shared/assistant';
import { FEATURES } from '../../api/about';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { itemLink, offeredOverview } from './todayModel';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const SESSION = '3f2a9c1e-0000-4000-8000-000000000001';

/** A session's prompt, as `GET /overview?needs_you=1` lists it (docs/hub-api.md §5.1). */
const PROMPT: AttentionItem = {
  kind: 'prompt',
  id: 'rp_0a1b2c3d4e5f',
  space: 'pro',
  title: 'Bash: npm test',
  ref: 'widgets · mac',
  reason: 'prompt',
  severity: 1,
  tone: 'attention',
  host: null,
  at: '2026-11-26T14:30:00Z',
  unread: true,
  repo: 'widgets',
  machine: 'mac',
  needs_answer: true,
  version: 'prompt|2026-11-26T14:30:00Z',
  seen: false,
  muted: true,
  session_id: SESSION,
};

const DEPLOYMENT: AttentionItem = {
  ...PROMPT,
  kind: 'deployment',
  id: 'd_0a1b2c3d',
  title: 'deploy',
  ref: 'widgets · production',
  reason: 'deploy_waiting',
  severity: 3,
  host: 'github',
  muted: false,
  session_id: undefined,
  url: 'https://github.com/acme/widgets/actions/runs/42',
  version: 'deploy_waiting|2026-11-26T14:00:00Z',
};

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

/** The hub's overview with the prompt first, every other row of À toi already opened. */
function served(): Overview {
  const overview = clone(fixtures.overview);
  overview.attention = [
    PROMPT,
    ...overview.attention.map((item) => ({ ...item, version: `${item.reason}|${item.at ?? ''}`, seen: true, muted: false })),
  ];
  overview.counts = { ...overview.counts, attention: overview.counts.attention + 1, unseen: 1, pro_unseen: 1, perso_unseen: 0 };
  return overview;
}

function hub(overview: Overview = served(), routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': () => ({ body: overview }),
    'POST /hub/v1/overview/seen': () => {
      overview.attention = overview.attention.map((item) => (item.id === PROMPT.id ? { ...item, seen: true } : item));
      return { body: { seen: [`prompt:${PROMPT.id}`] } };
    },
    ...routes,
  });
  return calls;
}

const attention = () => screen.getByRole('region', { name: 'À toi' });
const rowOf = (title: string) =>
  [...attention().querySelectorAll('.row')].find((node) => node.querySelector('.row__title')?.textContent === title) as HTMLElement;
const todayCount = () => screen.getByRole('link', { name: /Aujourd’hui/ }).querySelector('.sidebar__count')?.textContent ?? null;

describe('Aujourd’hui: À toi is the “Needs you” inbox', () => {
  it('asks the hub for the whole inbox and lists a session’s prompt, unread and muted', async () => {
    const calls = hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    expect(calls.find((call) => call.path.startsWith('/hub/v1/overview'))?.path).toContain('needs_you=1');
    const row = rowOf('Bash: npm test');
    expect(row).toHaveTextContent('Demande ton accord');
    expect(within(row).getByRole('img', { name: 'non lu' })).toBeInTheDocument();
    expect(within(row).getByRole('img', { name: 'Notifications coupées' })).toBeInTheDocument();
    expect(within(row).getByRole('link')).toHaveAttribute('href', `/lineup/session/${SESSION}`);
    // The rows already opened on another device carry no dot.
    expect(within(rowOf('Search the products by reference')).queryByRole('img', { name: /non lue?/ })).toBeNull();
    // The sidebar counts what was not opened yet.
    expect(todayCount()).toBe('1');
  });

  it('reads a row on every device once it is opened here', async () => {
    const calls = hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    await userEvent.click(within(rowOf('Bash: npm test')).getByRole('link'));
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    const post = calls.find((call) => call.method === 'POST');
    expect(post?.path).toBe('/hub/v1/overview/seen');
    expect(post?.body).toEqual({ items: [{ kind: 'prompt', id: PROMPT.id, version: PROMPT.version }] });
  });

  it('sends nothing when the row was opened already', async () => {
    const overview = served();
    overview.attention[0] = { ...PROMPT, seen: true };
    const calls = hub(overview);
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    await userEvent.click(within(rowOf('Bash: npm test')).getByRole('link'));
    expect(calls.filter((call) => call.method === 'POST')).toEqual([]);
  });

  it('marks a row handled, whatever its kind, behind the cancel toast', async () => {
    const calls = hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    await userEvent.click(within(rowOf('Bash: npm test')).getByRole('button', { name: 'Marquer comme traité' }));
    expect(rowOf('Bash: npm test')).toBeUndefined();
    expect(await screen.findByText('Marqué comme traité')).toBeInTheDocument();
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true), { timeout: 8000 });
    const post = calls.find((call) => call.method === 'POST');
    expect(post?.path).toBe('/hub/v1/overview/seen');
    expect(post?.body).toEqual({ items: [{ kind: 'prompt', id: PROMPT.id, version: PROMPT.version, handled: true }] });
  }, 15000);

  it('moves between rows with J and marks the focused one handled with E, undo kept', async () => {
    hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    await userEvent.keyboard('j');
    expect(document.activeElement).toBe(within(rowOf('Bash: npm test')).getByRole('link'));
    await userEvent.keyboard('s');
    expect(rowOf('Bash: npm test')).toBeDefined();
    await userEvent.keyboard('e');
    expect(rowOf('Bash: npm test')).toBeUndefined();
    await userEvent.keyboard('{Control>}z{/Control}');
    expect(rowOf('Bash: npm test')).toBeDefined();
  });

  it('offers no handled button to a hub without needs_you_handled', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES.filter((name) => name !== 'needs_you_handled') });
    hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    expect(within(attention()).queryByRole('button', { name: 'Marquer comme traité' })).toBeNull();
  });

  it('opens a deployment waiting on GitHub, in a new tab', () => {
    expect(itemLink(DEPLOYMENT)).toEqual({ to: null, href: DEPLOYMENT.url });
    expect(itemLink({ ...DEPLOYMENT, url: 'javascript:alert(1)' })).toBeNull();
    expect(itemLink({ ...PROMPT, session_id: undefined })).toBeNull();
  });

  it('says WhatsApp needs the user, and opens Settings', async () => {
    const channel: AttentionItem = {
      ...DEPLOYMENT,
      kind: 'channel',
      id: 'whatsapp',
      space: 'perso',
      title: 'WhatsApp',
      ref: null,
      reason: 'channel_relink',
      host: null,
      repo: null,
      url: undefined,
      needs_answer: false,
      channel: 'whatsapp',
      restarts: 0,
      version: 'channel_relink|2026-11-26T14:00:00Z',
    };
    expect(itemLink(channel)).toEqual({ to: '/settings' });
    const overview = served();
    overview.attention = [channel, ...overview.attention];
    hub(overview);
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    const row = rowOf('WhatsApp');
    expect(row).toHaveTextContent('Relie le téléphone à nouveau');
    expect(within(row).getByRole('link')).toHaveAttribute('href', '/lineup/settings');
  });

  it('hides a prompt when the sessions are off, and a deployment when the dev activity is', () => {
    const overview = { ...served(), attention: [PROMPT, DEPLOYMENT] };
    const kept = (off: string) => offeredOverview(overview, (feature) => feature !== off).attention.map((item) => item.kind);
    expect(kept('sessions')).toEqual(['deployment']);
    expect(kept('dev')).toEqual(['prompt']);
  });
});

describe('an older hub, without “needs_you”', () => {
  it('is asked the overview as before, and the dots stay its own', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES.filter((name) => name !== 'needs_you') });
    const older = clone(fixtures.overview);
    const calls = hub(older);
    renderApp('/today');
    await screen.findByRole('region', { name: 'À toi' });
    expect(calls.find((call) => call.path.startsWith('/hub/v1/overview'))?.path).not.toContain('needs_you');
    expect(within(rowOf('Search the products by reference')).getByRole('img', { name: /non lue?/ })).toBeInTheDocument();
    await userEvent.click(within(rowOf('Search the products by reference')).getByRole('link'));
    expect(calls.filter((call) => call.method === 'POST')).toEqual([]);
    expect(todayCount()).toBe(String(older.attention.length));
  });
});

describe('Réglages › À toi', () => {
  const SETTINGS: NeedsYouSettings = {
    muted_repos: ['widgets'],
    muted_machines: [],
    sounds: { session_prompt: 'none', pr_attention: 'default' },
    sound_choices: ['default', 'none'],
  };

  function settingsHub() {
    let kept = clone(SETTINGS);
    const calls = hub(served(), {
      'GET /hub/v1/needs-you/settings': () => ({ body: kept }),
      'PUT /hub/v1/needs-you/settings': (init) => {
        kept = { ...kept, ...(JSON.parse(String(init.body)) as Partial<NeedsYouSettings>) };
        return { body: kept };
      },
    });
    renderApp('/settings');
    return calls;
  }

  const section = () => screen.getByRole('region', { name: 'À toi' });

  it('lists what is muted and mutes a computer for every device', async () => {
    const calls = settingsHub();
    await screen.findByRole('region', { name: 'À toi' });
    expect(within(section()).getByText('widgets')).toBeInTheDocument();
    expect(within(section()).getByText('Aucun')).toBeInTheDocument();
    await userEvent.type(within(section()).getByLabelText('Ordinateur'), 'mac');
    await userEvent.click(within(section()).getAllByRole('button', { name: 'Couper' })[1]!);
    await waitFor(() => expect(calls.find((call) => call.method === 'PUT')?.body).toEqual({ muted_machines: ['mac'] }));
    expect(await within(section()).findByRole('button', { name: 'Réactiver mac' })).toBeInTheDocument();
  });

  it('unmutes a repository', async () => {
    const calls = settingsHub();
    await screen.findByRole('region', { name: 'À toi' });
    await userEvent.click(within(section()).getByRole('button', { name: 'Réactiver widgets' }));
    await waitFor(() => expect(calls.find((call) => call.method === 'PUT')?.body).toEqual({ muted_repos: [] }));
  });

  it('chooses a sound per kind of notification', async () => {
    const calls = settingsHub();
    const sounds = await screen.findByRole('region', { name: 'Sons' });
    const prompt = within(sounds).getByLabelText('Demande d’une session');
    expect(prompt).toHaveValue('none');
    await userEvent.selectOptions(within(sounds).getByLabelText('Pipeline en échec'), 'none');
    await waitFor(() =>
      expect(calls.find((call) => call.method === 'PUT')?.body).toEqual({
        sounds: { session_prompt: 'none', pr_attention: 'default', run_failed: 'none' },
      }),
    );
  });

  it('is not shown by a hub that does not keep these settings', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES.filter((name) => name !== 'needs_you') });
    settingsHub();
    await screen.findByRole('heading', { name: 'Réglages' });
    expect(screen.queryByRole('region', { name: 'À toi' })).toBeNull();
  });
});
