import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it } from 'vitest';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { graphFixture, mockCanvas } from './testing';

const TITLE = 'Fiches regroupées';
const MERGE = { id: 'mg_0123456789abcdef', at: '2026-12-29T05:41:00+01:00', name: 'boiler', title: 'La chaudière', notes: ['Chaudière', 'Son conduit'] };
const UNDO = `POST /hub/v1/kb/merges/${MERGE.id}/undo`;

function routes(merges: object[], undo?: MockRoutes[string]): MockRoutes {
  return {
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/kb/graph': { body: graphFixture() },
    'GET /hub/v1/kb/merges': { body: { merges } },
    ...(undo ? { [UNDO]: undo } : {}),
  };
}

describe('Notes brought together', () => {
  beforeEach(() => {
    signIn();
    mockCanvas();
  });

  it('names what each was made of, and puts the notes apart again', async () => {
    mockFetch(routes([MERGE], { body: { merges: [] } }));
    renderApp('/note');
    expect(await screen.findByRole('heading', { name: TITLE })).toBeInTheDocument();
    expect(screen.getByText(/29 décembre 2026 · À partir de : Chaudière ; Son conduit/)).toBeInTheDocument();
    await userEvent.setup().click(screen.getByRole('button', { name: /Séparer.*La chaudière/ }));
    expect(await screen.findByText(/séparées, comme avant/)).toBeInTheDocument();
    await waitFor(() => expect(screen.queryByRole('heading', { name: TITLE })).not.toBeInTheDocument());
  });

  it('says when a note changed since', async () => {
    mockFetch(routes([MERGE], { status: 409, body: { detail: 'Changed.', code: 'changed' } }));
    renderApp('/note');
    await userEvent.setup().click(await screen.findByRole('button', { name: /Séparer.*La chaudière/ }));
    expect(await screen.findByText(/ne peut plus être séparée/)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: TITLE })).toBeInTheDocument();
  });

  it('shows nothing when the night changed nothing', async () => {
    const calls = mockFetch(routes([]));
    renderApp('/note');
    await waitFor(() => expect(calls.some((call) => call.path === '/hub/v1/kb/merges')).toBe(true));
    expect(screen.queryByRole('heading', { name: TITLE })).not.toBeInTheDocument();
  });
});
