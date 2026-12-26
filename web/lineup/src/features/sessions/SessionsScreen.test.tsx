import { cleanup, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { SESSION_ID, sessionFixtures, syntheticPage } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');

/** French copy has no-break spaces, which Testing Library folds in the page but not in a string. */
function nb(text: string): RegExp {
  return new RegExp(`^${text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/ /g, '\\s')}$`);
}

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function routes(extra: MockRoutes = {}): MockRoutes {
  return {
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': (_init, url) => ({
      body: url.searchParams.get('kind') === 'automation' ? sessionFixtures.automation : sessionFixtures.sessions,
    }),
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/search': { body: sessionFixtures.search },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: (_init, url) => ({
      body: url.searchParams.get('stream') === 'agent-a7c1' ? sessionFixtures.agentMessages : sessionFixtures.messages,
    }),
    ...extra,
  };
}

function open(path: string, extra?: MockRoutes) {
  signIn();
  const calls = mockFetch(routes(extra));
  const view = renderApp(path);
  return { ...view, calls };
}

describe('Sessions list', () => {
  beforeEach(() => window.localStorage.setItem('lineup.sessions.grouped', '1'));
  afterEach(() => window.localStorage.removeItem('lineup.sessions.grouped'));

  it('lists the sessions by computer, repo and branch, with their last prompt and PR capsules', async () => {
    open('/session');
    const mac = await screen.findByRole('region', { name: 'mac' });
    expect(within(mac).getByLabelText('5 sessions')).toBeInTheDocument();
    expect(within(mac).getAllByRole('heading', { level: 3 }).map((heading) => heading.textContent)).toEqual(['widgets', 'lineup']);
    // Under a repo, one node per worktree and branch, the latest first.
    expect(
      within(mac)
        .getAllByRole('heading', { level: 4 })
        .map((heading) => heading.textContent),
    ).toEqual([
      'fix/importer/paris-dates',
      'main',
      'test/cart/e2e',
      'feat/hub/native-appworktree hub-app',
      'feat/reminders/offline',
    ]);
    const importer = within(mac).getByRole('link', { name: /Fix the statement importer dates/ });
    expect(importer).toHaveAttribute('href', `/lineup/session/${SESSION_ID}`);
    // The headers say the repo, the branch and the computer: the row does not repeat them.
    expect(importer).not.toHaveTextContent('fix/importer/paris-dates');
    expect(importer).toHaveTextContent('1 sous-agent');
    expect(importer).toHaveTextContent('Ouvre la PR.');
    expect(within(importer).getByRole('img', { name: 'Au repos' })).toBeInTheDocument();
    expect(importer).toHaveTextContent('ouverte en ce moment');
    expect(within(mac).getByRole('link', { name: 'Ouvrir la PR #412' })).toHaveAttribute(
      'href',
      'https://github.com/acme/widgets/pull/412',
    );
    const windows = screen.getByRole('region', { name: 'windows' });
    expect(within(windows).getByLabelText('2 sessions')).toBeInTheDocument();
    expect(within(windows).getAllByRole('link')[0]).toHaveTextContent('shop-api');
    expect(await screen.findByText('Indexé depuis le 22 nov. · 8 sessions')).toBeInTheDocument();
    expect(screen.getByText(/^mac · il y a 5/)).toBeInTheDocument();
  });

  it('folds a branch, a repo and a computer, and remembers it', async () => {
    window.localStorage.removeItem('lineup.sessions.folded');
    const user = userEvent.setup({ delay: null });
    const view = open('/session');
    const mac = await screen.findByRole('region', { name: 'mac' });
    const fold = (name: RegExp) => within(mac).getByRole('button', { name });
    const importer = () => within(mac).queryByRole('link', { name: /Fix the statement importer dates/ });

    await user.click(fold(/^fix\/importer\/paris-dates/));
    expect(importer()).toBeNull();
    expect(fold(/^fix\/importer\/paris-dates/)).toHaveAttribute('aria-expanded', 'false');
    await user.click(fold(/^fix\/importer\/paris-dates/));
    expect(importer()).toBeInTheDocument();

    await user.click(fold(/^widgets/));
    expect(importer()).toBeNull();
    expect(within(mac).getAllByRole('heading', { level: 3 })[0]).toHaveTextContent('widgets3');

    await user.click(fold(/^mac/));
    expect(within(mac).queryAllByRole('heading', { level: 3 })).toEqual([]);
    expect(within(mac).getByLabelText('5 sessions')).toBeInTheDocument();

    view.unmount();
    open('/session');
    const again = await screen.findByRole('region', { name: 'mac' });
    expect(within(again).queryAllByRole('link')).toEqual([]);
    window.localStorage.removeItem('lineup.sessions.folded');
  });

  it('puts the sessions that wait for the user first, above the filters, and says how many sub-agents work', async () => {
    const [first, second, ...rest] = sessionFixtures.sessions.sessions;
    const live = { state: 'needs_you', reason: 'permission', tool: 'Bash', at: '2026-11-26T14:30:00Z', since: '2026-11-26T14:30:00Z' };
    open('/session', {
      'GET /hub/v1/sessions': {
        body: {
          ...sessionFixtures.sessions,
          sessions: [{ ...first!, machine: 'tower', repo: null, branch: null }, { ...second!, agents: 3, agents_working: 1, live }, ...rest],
        },
      },
    });
    const mac = await screen.findByRole('region', { name: 'mac' });
    const waiting = screen.getByRole('region', { name: 'À toi' });
    const importer = within(waiting).getByRole('link', { name: /Fix the statement importer dates/ });
    expect(importer).toHaveTextContent('3 sous-agents · 1 en cours');
    // Out of the tree: it names its own place, and shows once.
    expect(importer).toHaveTextContent('fix/importer/paris-dates');
    expect(within(mac).queryByRole('link', { name: /Fix the statement importer dates/ })).toBeNull();
    const filters = screen.getByRole('button', { name: 'Filtrer' });
    expect(waiting.compareDocumentPosition(filters) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    const tower = screen.getByRole('region', { name: 'tower' });
    expect(within(tower).getByRole('heading', { level: 3 })).toHaveTextContent('Sans dépôt');
    expect(within(tower).getByRole('heading', { level: 4 })).toHaveTextContent('Sans branche');
  });

  it('filters by kind, repo and computer through the API', async () => {
    const { calls } = open('/session');
    await screen.findByRole('region', { name: 'mac' });
    await userEvent.click(screen.getByRole('button', { name: 'Filtrer' }));
    await userEvent.click(screen.getByRole('button', { name: 'Automatisations' }));
    await waitFor(() => expect(calls.some((call) => call.path.includes('kind=automation'))).toBe(true));
    await userEvent.selectOptions(await screen.findByRole('combobox', { name: 'Ordinateur' }), 'windows');
    await waitFor(() => expect(calls.some((call) => call.path.includes('machine=windows'))).toBe(true));
    await userEvent.selectOptions(screen.getByRole('combobox', { name: 'Dépôt' }), 'widgets');
    await waitFor(() => expect(calls.some((call) => call.path.includes('repo=widgets'))).toBe(true));
  });

  it('says when nothing was uploaded yet', async () => {
    open('/session', { 'GET /hub/v1/sessions': { body: sessionFixtures.empty } });
    expect(await screen.findByText('Aucune session envoyée.')).toBeInTheDocument();
    expect(screen.getByText(/Connecte un ordinateur/)).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Connecter un ordinateur' })).toHaveAttribute('href', expect.stringContaining('/settings/devices'));
  });

  it('says it is offline with nothing kept', async () => {
    signIn();
    mockFetch(routes());
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => {
        throw new TypeError('Failed to fetch');
      }),
    );
    renderApp('/session');
    expect(await screen.findByText('Hors ligne, et rien en mémoire pour l’instant.')).toBeInTheDocument();
  });
});

describe('Sessions flat list', () => {
  beforeEach(() => window.localStorage.removeItem('lineup.sessions.grouped'));

  it('lists what works and what is recent, each row naming its place, until grouping is asked for', async () => {
    open('/session');
    const recent = await screen.findByRole('region', { name: 'Récentes' });
    expect(screen.queryByRole('region', { name: 'mac' })).toBeNull();
    const importer = screen.getByRole('link', { name: /Fix the statement importer dates/ });
    expect(importer).toHaveTextContent('fix/importer/paris-dates');
    expect(importer).toHaveTextContent('mac');
    expect(recent).toBeInTheDocument();

    await userEvent.click(screen.getByRole('button', { name: 'Filtrer' }));
    await userEvent.click(screen.getByRole('checkbox', { name: 'Grouper par ordinateur et dépôt' }));
    expect(await screen.findByRole('region', { name: 'mac' })).toBeInTheDocument();
    expect(window.localStorage.getItem('lineup.sessions.grouped')).toBe('1');
    window.localStorage.removeItem('lineup.sessions.grouped');
  });

  it('shows an active filter as a chip that removes it', async () => {
    open('/session');
    await screen.findByRole('region', { name: 'Récentes' });
    await userEvent.click(screen.getByRole('button', { name: 'Filtrer' }));
    await userEvent.click(screen.getByRole('button', { name: 'Automatisations' }));
    await userEvent.keyboard('{Escape}');
    const chip = await screen.findByRole('button', { name: /Retirer.*Automatisations/ });
    await userEvent.click(chip);
    expect(screen.queryByRole('button', { name: /Retirer.*Automatisations/ })).toBeNull();
  });
});

describe('Sessions search', () => {
  it('shows the snippets with the hit highlighted, each leading to its message', async () => {
    const { calls } = open('/session?q=importer');
    expect(await screen.findByText('1 résultat dans 1 session')).toBeInTheDocument();
    const mark = screen.getByText('importers');
    expect(mark.tagName).toBe('MARK');
    expect(screen.queryByText(/«/)).toBeNull();
    const hit = mark.closest('a')!;
    expect(hit).toHaveTextContent('Consigne · 14:11');
    const href = new URL(hit.getAttribute('href')!, 'http://x');
    expect(href.pathname).toBe(`/lineup/session/${SESSION_ID}`);
    expect(Object.fromEntries(href.searchParams)).toEqual({ m: '0', agent: 'agent-a7c1', q: 'importer' });
    const search = calls.find((call) => call.path.startsWith('/hub/v1/sessions/search'))!;
    expect(search.path).toContain('q=importer');
    expect(search.path).toContain('kind=interactive');
  });

  it('offers the automations when nothing matches', async () => {
    const { calls } = open('/session?q=zzz', { 'GET /hub/v1/sessions/search': { body: sessionFixtures.searchEmpty } });
    expect(await screen.findByText(nb('Aucun message ne contient « zzz ».'))).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Chercher aussi dans les automatisations' }));
    await waitFor(() => expect(calls.some((call) => call.path.includes('/sessions/search') && call.path.includes('kind=all'))).toBe(true));
  });
});

describe('Transcript', () => {
  it('renders the header, prompts, replies with code, tools, sub-agents and markers', async () => {
    open(`/session/${SESSION_ID}`);
    expect(await screen.findByRole('heading', { level: 1, name: 'Fix the statement importer dates' })).toBeInTheDocument();
    await screen.findByText('Ouverte sur mac');
    expect(screen.getByText('26 nov., 14:02 – 14:24')).toBeInTheDocument();
    expect(screen.getAllByText('Toi · 14:02').length).toBeGreaterThan(0);
    const code = screen.getByText(/moment = datetime/);
    expect(code.closest('pre')).not.toBeNull();
    expect(screen.getByText('Europe/Paris').tagName).toBe('CODE');
    expect(screen.getByText('2 outils · Grep 1 · Read 1')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /Agent.: Check the other importers/ })).toBeInTheDocument();
    expect(screen.getByText('Contexte compacté')).toBeInTheDocument();
    expect(screen.getByText(nb('Tour de 5 min 12'))).toBeInTheDocument();
    expect(screen.getByText('/compact')).toBeInTheDocument();
  });

  it('unfolds a turn of tools with each call’s mark, and says once that outputs are not kept', async () => {
    open(`/session/${SESSION_ID}`);
    const line = await screen.findByRole('button', { name: /5 outils/ });
    expect(line).toHaveAccessibleName(/1 erreur/);
    await userEvent.click(line);
    expect(screen.getAllByRole('img', { name: 'erreur' })).toHaveLength(1);
    expect(screen.getByText('Les sorties d’outils ne sont pas conservées.')).toBeInTheDocument();
  });

  it('copies « claude --resume » for the session', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    await user.click(await screen.findByRole('button', { name: 'Copier la commande de reprise' }));
    expect(await navigator.clipboard.readText()).toBe(`claude --resume ${SESSION_ID}`);
    expect(await screen.findByText('Commande de reprise copiée')).toBeInTheDocument();
  });

  it.each([
    ['/Users/me/dev/widgets', `cd '/Users/me/dev/widgets' && claude --resume ${SESSION_ID}`],
    ['C:\\Users\\me\\widgets', `cd "C:\\Users\\me\\widgets" && claude --resume ${SESSION_ID}`],
  ])('copies the resume command with « cd » into the session’s folder (%s)', async (cwd, expected) => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, cwd } } },
    });
    await user.click(await screen.findByRole('button', { name: 'Copier la commande de reprise' }));
    expect(await navigator.clipboard.readText()).toBe(expected);
  });

  it('offers no resume command for an id that is not a UUID', async () => {
    open('/session/not-a-uuid', {
      'GET /hub/v1/sessions/not-a-uuid': { body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, id: 'not-a-uuid' } } },
      'GET /hub/v1/sessions/not-a-uuid/messages': { body: sessionFixtures.messages },
    });
    await screen.findByText('Ouverte sur mac');
    expect(screen.queryByRole('button', { name: 'Copier la commande de reprise' })).toBeNull();
  });

  it('opens a sub-agent from its turn and goes back to the session', async () => {
    const { router } = open(`/session/${SESSION_ID}`);
    await userEvent.click(await screen.findByRole('button', { name: /Agent.: Check the other importers/ }));
    expect(await screen.findByText('Consigne · 14:11')).toBeInTheDocument();
    expect(router.state.location.search).toBe('?agent=agent-a7c1');
    expect(screen.getByRole('heading', { level: 1, name: 'Check the other importers' })).toBeInTheDocument();
    await userEvent.click(screen.getByRole('link', { name: 'Retour à la session' }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Fix the statement importer dates' })).toBeInTheDocument();
  });

  it('shows the sub-agents in a strip above the transcript, flat and without states from an older hub', async () => {
    open(`/session/${SESSION_ID}`);
    const strip = await screen.findByRole('region', { name: 'Sous-agents' });
    const head = within(strip).getByRole('button', { expanded: false });
    expect(head).toHaveTextContent('Sous-agents1 sous-agent');
    await userEvent.click(head);
    const node = within(strip).getByRole('button', { name: /Check the other importers/ });
    expect(node).toHaveTextContent('Explore');
    expect(node).toHaveTextContent('3 messages');
    expect(strip.querySelector('[data-status]')).toBeNull();
  });

  it('draws the sub-agents as a tree with their state and latest activity, each opening its transcript', async () => {
    const agents = [
      { ...sessionFixtures.session.agents[0]!, state: 'done', parent: null, activity: 'Grep: parse_date', last_at: '2026-11-26T13:12:00Z' },
      { stream: 'agent-b2', type: 'general-purpose', description: 'Run the importer tests', launched_at_index: 9, messages: 12, state: 'working', parent: null, activity: 'Bash: npm test -- importers' },
      { stream: 'agent-c3', type: 'Explore', description: 'Read the fixtures', launched_at_index: null, messages: 4, state: 'later_state', parent: 'agent-b2', activity: null },
      { stream: 'agent-d4', type: null, description: null, launched_at_index: null, messages: 0, state: null, parent: 'nowhere', extra: { new: true } },
    ];
    const { router } = open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: { ...sessionFixtures.session, agents } },
    });
    const strip = await screen.findByRole('region', { name: 'Sous-agents' });
    const head = within(strip).getByRole('button', { expanded: false });
    expect(head).toHaveTextContent('1 en cours · 1 terminé');
    expect(head.querySelector('[data-status="working"]')).not.toBeNull();
    await userEvent.click(head);
    const nodes = within(strip).getAllByRole('listitem');
    expect(nodes.map((node) => node.style.paddingInlineStart)).toEqual(['0px', '0px', '18px', '0px']);
    expect(nodes[1]).toHaveTextContent('Bash: npm test -- importers');
    expect(nodes[1]!.querySelector('[data-status="working"]')).not.toBeNull();
    expect(nodes[2]!.querySelector('[data-status="idle"]')).not.toBeNull();
    expect(nodes[3]!.querySelector('[data-status]')).toBeNull();
    // The card in the transcript carries the same state and activity.
    const card = screen.getByRole('button', { name: /Agent.: Check the other importers/ });
    expect(card).toHaveTextContent('Terminé');
    expect(card).toHaveTextContent('Grep: parse_date');
    expect(card.querySelector('[data-status="done"]')).not.toBeNull();
    await userEvent.click(within(nodes[0]!).getByRole('button'));
    expect(router.state.location.search).toBe('?agent=agent-a7c1');
  });

  it('shows the branch, the worktree and the folder of the session', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: {
        body: {
          ...sessionFixtures.session,
          session: { ...sessionFixtures.session.session, worktree: 'paris-dates', cwd: '/Users/me/dev/widgets-paris-dates' },
        },
      },
    });
    await screen.findByText('Ouverte sur mac');
    const header = document.querySelector('.transcript-header')!;
    expect(within(header as HTMLElement).getByText('widgets')).toBeInTheDocument();
    expect(within(header as HTMLElement).getByText('fix/importer/paris-dates')).toBeInTheDocument();
    expect(within(header as HTMLElement).getByText('worktree paris-dates')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Infos de la session' }));
    expect(screen.getByText('Dossier')).toBeInTheDocument();
    expect(screen.getByText('/Users/me/dev/widgets-paris-dates')).toBeInTheDocument();
  });

  it('links a session under Remote Control to the Claude app, and only that one', async () => {
    const link = 'https://claude.ai/code/session_01Fake';
    open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: {
        body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, remote_control_url: link } },
      },
    });
    const anchor = await screen.findByRole('link', { name: 'Ouvrir dans l’app Claude' });
    expect(anchor).toHaveAttribute('href', link);
    expect(anchor).toHaveAttribute('rel', 'noreferrer noopener');
    cleanup();
    open(`/session/${SESSION_ID}`);
    await screen.findByText('Ouverte sur mac');
    expect(screen.queryByRole('link', { name: 'Ouvrir dans l’app Claude' })).toBeNull();
  });

  it('leads back to the list from the transcript’s toolbar', async () => {
    open(`/session/${SESSION_ID}?kind=all`);
    const back = await screen.findByRole('link', { name: 'Retour aux sessions' });
    expect(back).toHaveAttribute('href', '/lineup/session?kind=all');
  });

  it('hides and shows the list around an open session, and remembers it on this device', async () => {
    const user = userEvent.setup();
    window.localStorage.removeItem('lineup.sessions.listHidden');
    open(`/session/${SESSION_ID}`);
    const hide = await screen.findByRole('button', { name: 'Masquer la liste des sessions' });
    expect(document.querySelector('.sessions-focus')).not.toHaveClass('is-list-hidden');
    await user.click(hide);
    expect(document.querySelector('.sessions-focus')).toHaveClass('is-list-hidden');
    expect(window.localStorage.getItem('lineup.sessions.listHidden')).toBe('true');
    await user.click(screen.getByRole('button', { name: 'Afficher la liste des sessions' }));
    expect(document.querySelector('.sessions-focus')).not.toHaveClass('is-list-hidden');
    window.localStorage.removeItem('lineup.sessions.listHidden');
  });

  it('jumps to the message of a deep link and highlights it', async () => {
    const { calls } = open(`/session/${SESSION_ID}?m=12`);
    await screen.findByText('Ouvre la PR.', { selector: '.prompt-block__text' });
    const article = document.querySelector('[data-message="12"]')!;
    await waitFor(() => expect(article.classList.contains('is-highlighted')).toBe(true));
    expect(calls.some((call) => call.path.startsWith(`/hub/v1/sessions/${SESSION_ID}/messages`))).toBe(true);
  });

  it('finds in the transcript with next and previous', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    await screen.findByText('Ouverte sur mac');
    await user.click(screen.getByRole('button', { name: 'Chercher' }));
    await user.type(screen.getByRole('textbox', { name: 'Chercher dans la session' }), 'import');
    expect(await screen.findByText('1 sur 6')).toBeInTheDocument();
    await user.keyboard('{Enter}');
    expect(screen.getByText('2 sur 6')).toBeInTheDocument();
    await user.keyboard('{Shift>}{Enter}{/Shift}');
    expect(screen.getByText('1 sur 6')).toBeInTheDocument();
    expect(document.querySelectorAll('mark.find-mark').length).toBeGreaterThan(0);
    await user.click(screen.getByRole('button', { name: 'Résultat suivant' }));
    expect(screen.getByText('2 sur 6')).toBeInTheDocument();
  });

  it('shows the Sommaire and jumps to a prompt', async () => {
    open(`/session/${SESSION_ID}`);
    await userEvent.click(await screen.findByRole('button', { name: 'Sommaire' }));
    const outline = screen.getByRole('complementary', { name: 'Sommaire' });
    const items = within(outline).getAllByRole('button').filter((b) => b.classList.contains('outline__item'));
    expect(items.map((item) => item.textContent)).toEqual([
      expect.stringContaining('décalées d'),
      expect.stringContaining('Lance un agent'),
      expect.stringContaining('Ouvre la PR.'),
    ]);
  });

  it('drafts a handoff about the session and creates it', async () => {
    const { calls } = open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/handoffs/draft': { body: sessionFixtures.draft },
      'POST /hub/v1/handoffs': { status: 201, body: { handoff: { id: 'h1', title: 'x', space: 'pro' } } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Confier à un agent' }));
    const dialog = screen.getByRole('dialog', { name: 'Confier à un agent' });
    expect(await within(dialog).findByDisplayValue('Corriger shop-api #77')).toBeInTheDocument();
    const draft = calls.find((call) => call.path === '/hub/v1/handoffs/draft')!;
    expect(draft.body).toMatchObject({ about: { kind: 'session', id: SESSION_ID }, mode: 'continue', scope: 'read' });
    await userEvent.click(within(dialog).getByRole('radio', { name: 'Édition' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Créer le handoff' }));
    expect(await screen.findByText('Handoff créé · tu le reprends sur l’ordinateur')).toBeInTheDocument();
    const created = calls.find((call) => call.path === '/hub/v1/handoffs' && call.method === 'POST')!;
    expect(created.body).toMatchObject({ title: 'Corriger shop-api #77', scope: 'edit', next_steps: expect.stringContaining('Récupérer') });
    expect(created.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('goes back to the list when the session is gone', async () => {
    window.localStorage.setItem('lineup.sessions.grouped', '1');
    const { router } = open('/session/0b1c2d3e-4f5a-4b6c-8d7e-9f0a1b2c3d4e');
    expect(await screen.findByRole('region', { name: 'mac' })).toBeInTheDocument();
    expect(router.state.location.pathname).toBe('/lineup/session');
    const toast = await screen.findByText(nb('Introuvable : cet élément a peut-être été fermé sur un ordinateur.'));
    expect(toast.closest('.toast')).not.toBeNull();
  });
});

describe('A very long session', () => {
  const TOTAL = 50_000;

  it('reads only the page it opens at and draws only what is near the viewport', async () => {
    const { calls } = open(`/session/${SESSION_ID}?m=25050`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: {
        body: { ...sessionFixtures.session, outline: [], session: { ...sessionFixtures.session.session, messages: TOTAL } },
      },
      [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: (_init, url) => ({ body: syntheticPage(url, TOTAL) }),
    });
    expect(await screen.findByText('Demande numéro 25050')).toBeInTheDocument();
    await waitFor(() => expect(document.querySelector('[data-message="25050"]')?.classList.contains('is-highlighted')).toBe(true));
    const reads = calls.filter((call) => call.path.startsWith(`/hub/v1/sessions/${SESSION_ID}/messages`));
    // One page, the one holding the message: its edges are far from the viewport.
    expect(reads.map((call) => call.path.split('?')[1])).toEqual(['after=24999&limit=100']);
    const drawn = document.querySelectorAll('[data-message]').length;
    expect(drawn).toBeGreaterThan(5);
    expect(drawn).toBeLessThan(60);
    expect(screen.queryByText('Réponse 25099')).toBeNull();
  });

  it('reads the earlier and later pages as their edges come into view', async () => {
    const { calls } = open(`/session/${SESSION_ID}?m=1000`, {
      [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: (_init, url) => ({ body: syntheticPage(url, 1005) }),
    });
    expect(await screen.findByText('Demande numéro 1000')).toBeInTheDocument();
    // The window is the last page (1000–1004): the earlier page's edge is in view.
    await waitFor(() => expect(calls.some((call) => call.path.includes('after=899'))).toBe(true));
    expect(await screen.findByText('Réponse 999')).toBeInTheDocument();
  });

  it('reads the whole stream, 500 at a time, for find', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: (_init, url) => ({ body: syntheticPage(url, 1200) }),
    });
    await screen.findByText('Demande numéro 0');
    await user.click(screen.getByRole('button', { name: 'Chercher' }));
    await user.type(screen.getByRole('textbox', { name: 'Chercher dans la session' }), 'Demande numéro 1190');
    expect(await screen.findByText('1 sur 1', {}, { timeout: 10_000 })).toBeInTheDocument();
    const whole = calls.filter((call) => call.path.includes('limit=500'));
    expect(whole.map((call) => new URL(call.path, 'http://x').searchParams.get('after'))).toEqual(['99', '599', '1099']);
  });
});
