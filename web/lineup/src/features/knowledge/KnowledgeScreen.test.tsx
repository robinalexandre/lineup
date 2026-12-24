import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { graphFixture, mockCanvas, noteFixture, withAssistantFacts } from './testing';

/** Keeps the no-break spaces of the French copy, which the default normalizer turns into spaces. */
const raw = { normalizer: (text: string) => text.trim() };

function routes(extra: MockRoutes = {}): MockRoutes {
  return {
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/kb/graph': { body: graphFixture() },
    'GET /hub/v1/kb/notes/acme-deploy-window': { body: noteFixture() },
    ...extra,
  };
}

describe('Savoir', () => {
  beforeEach(() => {
    signIn();
    mockCanvas();
  });

  it('shows the map, its summary, the legend and the groups', async () => {
    const calls = mockFetch(routes());
    renderApp('/note');
    const map = await screen.findByRole('application', { name: /Carte, 262 fiches, 11 groupes/ });
    expect(map.tagName).toBe('CANVAS');
    expect(screen.getByText('262 fiches · 11 groupes', { ...raw, selector: '.knowledge__summary' })).toBeInTheDocument();
    expect(calls.some((call) => call.path === '/hub/v1/kb/graph?space=all')).toBe(true);
    expect(screen.getByRole('combobox', { name: /Couleur/ })).toHaveValue('type');
    expect(screen.getByRole('button', { name: 'Vue d’ensemble' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'security, infra, 40 fiches' })).toBeInTheDocument();
  });

  it('groups by source: Sam and Connaissances first, and a source keeps only itself on the map', async () => {
    mockFetch(routes({ 'GET /hub/v1/kb/graph': { body: withAssistantFacts(graphFixture(), 3) } }));
    const user = userEvent.setup();
    renderApp('/note');
    await user.click(await screen.findByRole('radio', { name: 'Par source' }));
    const sources = screen.getAllByRole('button', { pressed: false }).filter((b) => b.classList.contains('ksource__row'));
    expect(sources[0]).toHaveAccessibleName(/^Sam, 3 fiches/);
    expect(sources[1]).toHaveAccessibleName(/^Connaissances, /);
    await user.click(sources[1]!);
    expect(sources[1]).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByLabelText('Filtres, 1 actif', raw)).toBeInTheDocument();
    // The other sources stay listed.
    expect(screen.getAllByRole('button').filter((b) => b.classList.contains('ksource__row')).length).toBe(sources.length);
    expect(JSON.parse(window.localStorage.getItem('lineup.knowledge.v1')!).groupsMode).toBe('bySource');
  });

  it('lands on a fiche from its deep link, with the body and its neighbours', async () => {
    mockFetch(routes());
    renderApp('/note/acme-deploy-window');
    expect(await screen.findByRole('heading', { name: 'Acme deploys only on Tuesdays' })).toBeInTheDocument();
    expect(screen.getByRole('application')).toHaveAccessibleName(/Fiche sélectionnée : Acme deploys only on Tuesdays\./);
    expect(await screen.findByText('Tuesdays', { selector: 'strong' })).toBeInTheDocument();
    expect(screen.getByText('Créée le 1 février 2026')).toBeInTheDocument();
    expect(screen.getByText(/Écrite par toi · PR acme\/widgets#398/)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Liens (2)' })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /How to roll back a widgets release, cite/ })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /Release notes come from merged PR titles, citée par/ })).toBeInTheDocument();
    expect(screen.getByText('0,63')).toBeInTheDocument();
    expect(screen.getByText('acme-old-runbook', { selector: '.kmd__missing' })).toBeInTheDocument();
  });

  it('selects a node clicked on the map, and walks to a linked fiche', async () => {
    mockFetch(
      routes({
        'GET /hub/v1/kb/notes/acme-rollback': {
          body: { ...noteFixture(), note: { ...noteFixture().note, id: 'acme-rollback', title: 'How to roll back a widgets release', body: 'Steps.' } },
        },
      }),
    );
    const user = userEvent.setup();
    const { router } = renderApp('/note/acme-deploy-window');
    const map = await screen.findByRole('application');
    const click = (x: number, y: number) => {
      fireEvent.pointerDown(map, { pointerId: 1, button: 0, clientX: x, clientY: y });
      fireEvent.pointerUp(map, { pointerId: 1, button: 0, clientX: x, clientY: y });
    };
    // Empty space deselects.
    // Let the camera fly to the deep-linked fiche (450 ms): it lands at the centre of the canvas.
    await new Promise((resolve) => setTimeout(resolve, 800));
    click(2, 2);
    await waitFor(() => expect(router.state.location.pathname).toBe('/lineup/note'));
    await new Promise((resolve) => setTimeout(resolve, 50));
    // The centre holds the fiche or a neighbour's label: either way a fiche is selected.
    click(400, 300);
    await waitFor(() => expect(router.state.location.pathname).toMatch(/^\/lineup\/note\/[a-z0-9.-]+$/));
    await act(() => router.navigate('/note/acme-deploy-window', { replace: true }));
    await user.click(await screen.findByRole('button', { name: 'acme-rollback' }));
    expect(router.state.location.pathname).toBe('/lineup/note/acme-rollback');
    expect(await screen.findByRole('heading', { name: 'How to roll back a widgets release' })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Fiche précédente' }));
    expect(router.state.location.pathname).toBe('/lineup/note/acme-deploy-window');
    await user.click(screen.getByRole('button', { name: 'Fermer la fiche' }));
    expect(router.state.location.pathname).toBe('/lineup/note');
  });

  it('applies the toolbar scope: Perso keeps only Perso fiches in Liste', async () => {
    mockFetch(routes());
    const user = userEvent.setup();
    renderApp('/note');
    await user.click(await screen.findByRole('radio', { name: 'Liste' }));
    const list = document.querySelector('.klist') as HTMLElement;
    expect(within(list).getByText('254 fiches', raw)).toBeInTheDocument();
    await user.click(screen.getByRole('radio', { name: 'Perso' }));
    const count = graphFixture().graph.nodes.filter((n) => n.space === 'perso' && !n.expired).length;
    expect(within(list).getByText(`${count} fiches`, raw)).toBeInTheDocument();
    const rows = within(list).getAllByRole('link');
    expect(rows).toHaveLength(count);
    expect(rows[0]).toHaveAccessibleName(/, Perso, /);
  });

  it('filters by type and hides expired fiches unless asked', async () => {
    mockFetch(routes());
    const user = userEvent.setup();
    renderApp('/note');
    await user.click(await screen.findByRole('radio', { name: 'Liste' }));
    await user.click(screen.getByText('Filtres'));
    await user.click(screen.getByRole('button', { name: /^Décision/ }));
    const list = document.querySelector('.klist') as HTMLElement;
    const decisions = graphFixture().graph.nodes.filter((n) => n.type === 'decision');
    expect(within(list).getByText(`${decisions.filter((n) => !n.expired).length} fiches`, raw)).toBeInTheDocument();
    await user.click(screen.getByRole('checkbox', { name: 'Afficher les fiches expirées' }));
    expect(within(list).getByText(`${decisions.length} fiches`, raw)).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Réinitialiser' }));
    expect(within(list).getByText('254 fiches', raw)).toBeInTheDocument();
  });

  it('searches the titles at once, then the text on the server', async () => {
    const calls = mockFetch(
      routes({
        'GET /hub/v1/kb/search': {
          body: {
            q: 'tuesdays',
            hits: [
              { id: 'acme-deploy-window', title: 'Acme deploys only on Tuesdays', type: 'decision', space: 'pro', expired: false, score: 0.03, snippet: 'x' },
              { id: 'acme-rollback', title: 'How to roll back a widgets release', type: 'project', space: 'pro', expired: false, score: 0.02, snippet: 'Not on «Tuesdays» either.' },
            ],
          },
        },
      }),
    );
    const user = userEvent.setup();
    renderApp('/note');
    await user.type(await screen.findByRole('searchbox', { name: 'Rechercher dans Savoir' }), 'tuesdays');
    expect(screen.getByRole('heading', { name: 'Fiches' })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /Acme deploys only on Tuesdays/ })).toBeInTheDocument();
    expect(await screen.findByText('Tuesdays', { selector: 'mark' })).toBeInTheDocument();
    expect(calls.find((call) => call.path.startsWith('/hub/v1/kb/search'))?.path).toBe('/hub/v1/kb/search?q=tuesdays&space=all&expired=0&limit=12');
    expect(screen.getByText('2 fiches', { ...raw, selector: '.ksearch__count' })).toBeInTheDocument();
    await user.keyboard('{Escape}');
    expect(screen.queryByRole('heading', { name: 'Fiches' })).toBeNull();
  });

  it('says when nothing matches, and offers the expired fiches', async () => {
    mockFetch(routes({ 'GET /hub/v1/kb/search': { body: { q: 'zzz', hits: [] } } }));
    const user = userEvent.setup();
    renderApp('/note');
    await user.type(await screen.findByRole('searchbox'), 'zzz');
    expect(await screen.findByText('Rien pour « zzz ».', raw)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Chercher aussi dans les fiches expirées' })).toBeInTheDocument();
  });

  it('goes full screen and leaves with Esc', async () => {
    mockFetch(routes());
    const user = userEvent.setup();
    renderApp('/note');
    await user.click(await screen.findByRole('button', { name: 'Plein écran' }));
    expect(document.querySelector('.knowledge')).toHaveClass('is-fullscreen');
    await user.keyboard('{Escape}');
    expect(document.querySelector('.knowledge')).not.toHaveClass('is-fullscreen');
    expect(screen.getByRole('button', { name: 'Plein écran' })).toBeInTheDocument();
  });

  it('shows the native states: kb down (502), feature off (404), no fiche, layout building', async () => {
    mockFetch(routes({ 'GET /hub/v1/kb/graph': { status: 502, body: { detail: 'kb is unreachable.', code: 'upstream' } } }));
    const first = renderApp('/note');
    expect(await screen.findByText('Savoir indisponible')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
    first.unmount();

    mockFetch(routes({ 'GET /hub/v1/kb/graph': { status: 404, body: { detail: 'Not found.', code: 'not_found' } } }));
    const second = renderApp('/note');
    expect(await screen.findByText('La base de connaissances n’est pas activée sur le serveur.')).toBeInTheDocument();
    second.unmount();

    const empty = graphFixture();
    empty.graph.nodes = [];
    empty.graph.links = [];
    empty.graph.similar = [];
    empty.graph.clusters = [];
    mockFetch(routes({ 'GET /hub/v1/kb/graph': { body: empty } }));
    const third = renderApp('/note');
    expect(await screen.findByText('Aucune fiche pour l’instant.')).toBeInTheDocument();
    third.unmount();

    const building = graphFixture();
    building.graph.layout.status = 'building';
    for (const node of building.graph.nodes) node.pos = null;
    mockFetch(routes({ 'GET /hub/v1/kb/graph': { body: building } }));
    renderApp('/note');
    expect(await screen.findByText('La carte se calcule. Les fiches sont déjà dans la liste.')).toBeInTheDocument();
    expect(screen.queryByRole('application')).toBeNull();
    expect(screen.getByText('254 fiches', { ...raw, selector: '.klist__bar span' })).toBeInTheDocument();
  });

  it('tells a fiche that is gone, and deselects it', async () => {
    mockFetch(routes({ 'GET /hub/v1/kb/notes/acme-deploy-window': { status: 404, body: { detail: 'Unknown note.', code: 'not_found' } } }));
    const { router } = renderApp('/note/acme-deploy-window');
    expect(await screen.findByText('Introuvable : cette fiche a été renommée ou supprimée.', raw)).toBeInTheDocument();
    await waitFor(() => expect(router.state.location.pathname).toBe('/lineup/note'));
  });
});

describe('the pictures and videos of a fiche', () => {
  const urls = { createObjectURL: URL.createObjectURL, revokeObjectURL: URL.revokeObjectURL };
  const PICTURE = 'GET /hub/v1/kb/notes/acme-deploy-window/media/0';
  const VIDEO = 'GET /hub/v1/kb/notes/acme-deploy-window/media/2';

  beforeEach(() => {
    signIn();
    mockCanvas();
    Object.assign(URL, { createObjectURL: vi.fn(() => 'blob:media'), revokeObjectURL: vi.fn() });
  });
  afterEach(() => {
    Object.assign(URL, urls);
  });

  function pictured(extra: MockRoutes = {}): MockRoutes {
    const graph = graphFixture();
    graph.graph.nodes[0]!.media = ['image', 'video'];
    const note = noteFixture();
    note.note.media = [
      { n: 0, kind: 'image', mime: 'image/png', bytes: 2048, rev: 'aaa111', name: 'deploy-board.png' },
      { n: 1, kind: 'hologram' as 'image', mime: 'model/x', bytes: 1, rev: 'bbb', name: 'later.x' },
      { n: 2, kind: 'video', mime: 'video/mp4', bytes: 3_400_000, rev: 'ccc333', name: 'rollout.mp4' },
    ];
    return routes({
      'GET /hub/v1/kb/graph': { body: graph },
      'GET /hub/v1/kb/notes/acme-deploy-window': { body: note },
      [PICTURE]: { body: 'png', headers: { 'Content-Type': 'image/png' } },
      [VIDEO]: { body: 'mp4', headers: { 'Content-Type': 'video/mp4' } },
      ...extra,
    });
  }

  it('shows a picture, opens it over the window and closes it with Escape', async () => {
    const calls = mockFetch(pictured());
    const user = userEvent.setup();
    const { router } = renderApp('/note/acme-deploy-window');
    await user.click(await screen.findByRole('button', { name: 'Ouvrir l’image deploy-board.png' }));
    expect(screen.getByRole('dialog', { name: 'deploy-board.png' })).toBeInTheDocument();
    await user.keyboard('{Escape}');
    expect(screen.queryByRole('dialog')).toBeNull();
    // Escape closed the picture, not the fiche under it.
    expect(router.state.location.pathname).toBe('/lineup/note/acme-deploy-window');
    const asked = calls.filter((call) => call.path.includes('/media/'));
    expect(asked.map((call) => call.path)).toEqual(['/hub/v1/kb/notes/acme-deploy-window/media/0?v=aaa111']);
    expect(asked[0]!.headers.get('Authorization')).toMatch(/^Bearer /);
    expect(screen.queryByText('later.x')).toBeNull();
  });

  it('fetches a video only when it is played, and offers to save one the browser cannot read', async () => {
    const calls = mockFetch(pictured());
    const user = userEvent.setup();
    renderApp('/note/acme-deploy-window');
    const play = await screen.findByRole('button', { name: 'Lire la vidéo rollout.mp4' });
    expect(play).toHaveTextContent('3,2');
    expect(calls.some((call) => call.path.includes('/media/2'))).toBe(false);
    await user.click(play);
    const video = await screen.findByLabelText('rollout.mp4', { selector: 'video' });
    expect(video).toHaveAttribute('src', 'blob:media');
    fireEvent.error(video);
    expect(screen.getByRole('link', { name: 'Enregistrer la vidéo' })).toHaveAttribute('download', 'rollout.mp4');
  });

  it('says a picture is not available, with the text still there', async () => {
    mockFetch(pictured({ [PICTURE]: { status: 404, body: { detail: 'Unknown picture.', code: 'not_found' } } }));
    renderApp('/note/acme-deploy-window');
    expect(await screen.findByText(/deploy-board\.png n’est pas disponible/, undefined, { timeout: 4000 })).toBeInTheDocument();
    expect(screen.getByText('Tuesdays', { selector: 'strong' })).toBeInTheDocument();
  });

  it('marks its row in Liste, and keeps only such fiches when asked', async () => {
    mockFetch(pictured());
    const user = userEvent.setup();
    renderApp('/note');
    await user.click(await screen.findByRole('radio', { name: 'Liste' }));
    expect(screen.getByRole('link', { name: /^Acme deploys only on Tuesdays, .*avec image et vidéo/ })).toBeInTheDocument();
    await user.click(screen.getByText('Filtres', { selector: '.t-section-header' }));
    await user.click(screen.getByRole('checkbox', { name: /Seulement avec image ou vidéo/ }));
    expect(screen.getByText(/^1\sfiche$/, { ...raw, selector: '.klist__bar span' })).toBeInTheDocument();
  });

  it('offers no such filter on a server that says nothing of pictures', async () => {
    mockFetch(routes());
    renderApp('/note');
    expect(await screen.findByRole('checkbox', { name: 'Afficher les fiches expirées' })).toBeInTheDocument();
    expect(screen.queryByRole('checkbox', { name: /avec image/ })).toBeNull();
  });
});
