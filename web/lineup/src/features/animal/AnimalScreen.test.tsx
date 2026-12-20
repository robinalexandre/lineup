import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { encodeWav, mono } from './audioFile';

const NOW = new Date('2026-11-26T14:35:00Z');

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Assistant', languages: [] });
});

function open(routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/animal-translation': { body: fixtures.animalTranslation },
    ...routes,
  });
  renderApp('/animal-translation');
  return calls;
}

function trained() {
  const body = clone(fixtures.animalTranslation);
  body.training = {
    ...body.training,
    trained: true,
    recordings: 6,
    ready_contexts: 2,
    missing_recordings: 0,
    contexts: [
      { context: 'avant manger', count: 3, missing: 0 },
      { context: 'devant la porte', count: 3, missing: 0 },
    ],
  };
  return body;
}

const memo = () => new File([new Uint8Array([0, 0, 0, 32, 102, 116, 121, 112])], 'memo 5.m4a', { type: 'audio/x-m4a' });

describe('Animal translation', () => {
  it('says it is not trained yet, what it needs, and where each context stands', async () => {
    open();
    const heading = await screen.findByRole('heading', { level: 1, name: /Traduction animale/ });
    expect(heading).toHaveTextContent('bêta');
    const training = await screen.findByTestId('training');
    expect(training).toHaveTextContent('Pas encore entraîné');
    expect(training).toHaveTextContent('au moins 3 enregistrements pour chacun de 2 contextes');
    expect(screen.getByTestId('training-count')).toHaveTextContent('4 enregistrements pour l’instant, encore au moins 2 à ajouter');
    const contexts = within(training).getAllByRole('listitem');
    expect(contexts[0]).toHaveTextContent('avant manger');
    expect(contexts[0]).toHaveTextContent('3/3');
    expect(contexts[0]).toHaveTextContent('prêt');
    expect(contexts[1]).toHaveTextContent('devant la porte');
    expect(contexts[1]).toHaveTextContent('encore 2');
    // No interpretation before the training is complete.
    expect(screen.getByTestId('interpret-locked')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Interpréter' })).toBeNull();
    // The recordings, newest first, with their context.
    expect(screen.getByTestId('recording-a0000000000d1')).toHaveTextContent('devant la porte');
    expect(screen.getByTestId('recording-a0000000000a2')).toHaveTextContent('Sans nom');
    expect(screen.getByLabelText('Nom de l’animal')).toHaveValue('Sam');
  });

  it('imports a recording with its context, as a data URL, and refreshes', async () => {
    const calls = open({
      'POST /hub/v1/animal-translation/recordings': {
        status: 201,
        body: { recording: fixtures.animalTranslation.recordings[0], training: fixtures.animalTranslation.training },
      },
    });
    await screen.findByTestId('training');
    const submit = screen.getByRole('button', { name: 'Ajouter à l’entraînement' });
    await userEvent.click(submit);
    expect(screen.getByRole('alert')).toHaveTextContent('Choisis au moins un fichier audio.');

    const input = document.getElementById('animal-add-files') as HTMLInputElement;
    await userEvent.upload(input, [memo(), memo()]);
    expect(screen.getByTestId('animal-add-files-chosen')).toHaveTextContent('2 fichiers choisis');
    await userEvent.click(submit);
    expect(screen.getByRole('alert')).toHaveTextContent('deux ou trois mots');

    await userEvent.type(screen.getByLabelText('Contexte'), ' devant la porte ');
    await userEvent.click(submit);
    await waitFor(() => expect(calls.filter((call) => call.method === 'POST')).toHaveLength(2));
    const sent = calls.find((call) => call.method === 'POST')!.body as { context: string; name: string; audio: string };
    expect(sent.context).toBe('devant la porte');
    expect(sent.name).toBe('memo 5.m4a');
    expect(sent.audio).toMatch(/^data:audio\/x-m4a;base64,AAAAIGZ0eXA=$/);
    expect(await screen.findByText('2 enregistrements ajoutés')).toBeInTheDocument();
    await waitFor(() => expect(calls.filter((call) => call.method === 'GET' && call.path.endsWith('/animal-translation')).length).toBeGreaterThan(1));
  });

  it('interprets a sound as a guess with its confidence, and lets the right context be taught', async () => {
    const calls = open({
      'GET /hub/v1/animal-translation': { body: trained() },
      'POST /hub/v1/animal-translation/interpret': {
        body: {
          guess: {
            context: 'avant manger',
            confidence: 0.62,
            level: 'medium',
            familiar: true,
            ranking: [
              { context: 'avant manger', probability: 0.62 },
              { context: 'devant la porte', probability: 0.38 },
            ],
          },
          seconds: 1.2,
        },
      },
      'POST /hub/v1/animal-translation/recordings': {
        status: 201,
        body: { recording: fixtures.animalTranslation.recordings[0], training: trained().training },
      },
    });
    expect(await screen.findByTestId('training')).toHaveTextContent('Entraîné');
    expect(screen.queryByTestId('interpret-locked')).toBeNull();
    const input = document.getElementById('animal-interpret-file') as HTMLInputElement;
    await userEvent.upload(input, memo());
    await userEvent.click(screen.getByRole('button', { name: 'Interpréter' }));
    const guess = await screen.findByTestId('guess');
    expect(guess).toHaveTextContent('Supposition : « avant manger »');
    expect(guess).toHaveTextContent('moyennement sûr');
    expect(guess).toHaveTextContent('confiance 62 %');
    expect(within(guess).getByRole('list', { name: 'Les autres contextes' })).toHaveTextContent('devant la porte · 38 %');
    expect(guess).toHaveClass('animal-guess--medium');

    const taught = within(guess).getByLabelText('C’était en fait…');
    expect(taught).toHaveValue('avant manger');
    await userEvent.clear(taught);
    await userEvent.type(taught, 'veut un câlin');
    await userEvent.click(within(guess).getByRole('button', { name: 'Ajouter à l’entraînement' }));
    await waitFor(() => expect(calls.some((call) => call.method === 'POST' && call.path.endsWith('/recordings'))).toBe(true));
    const sent = calls.find((call) => call.method === 'POST' && call.path.endsWith('/recordings'))!.body as { context: string; audio: string };
    expect(sent.context).toBe('veut un câlin');
    expect(sent.audio).toMatch(/^data:audio\/x-m4a;base64,/);
  });

  it('says so when the sound is unlike anything learned', async () => {
    open({
      'GET /hub/v1/animal-translation': { body: trained() },
      'POST /hub/v1/animal-translation/interpret': {
        body: {
          guess: { context: 'avant manger', confidence: 0.1, level: 'low', familiar: false, ranking: [{ context: 'avant manger', probability: 0.1 }] },
          seconds: 0.4,
        },
      },
    });
    await screen.findByTestId('training');
    await userEvent.upload(document.getElementById('animal-interpret-file') as HTMLInputElement, memo());
    await userEvent.click(screen.getByRole('button', { name: 'Interpréter' }));
    const guess = await screen.findByTestId('guess');
    expect(guess).toHaveTextContent('ne ressemble à rien d’appris');
    expect(guess).toHaveClass('animal-guess--low');
  });

  it('shows a refused recording under the form, with the file named', async () => {
    open({
      'POST /hub/v1/animal-translation/recordings': {
        status: 422,
        body: { code: 'invalid', field: 'audio', detail: 'The recording is silent.' },
      },
    });
    await screen.findByTestId('training');
    await userEvent.upload(document.getElementById('animal-add-files') as HTMLInputElement, memo());
    await userEvent.type(screen.getByLabelText('Contexte'), 'litière');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter à l’entraînement' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('memo 5.m4a : The recording is silent.');
  });

  it('deletes a recording after a confirmation', async () => {
    const calls = open({ 'DELETE /hub/v1/animal-translation/recordings/a0000000000d1': { status: 204 } });
    await screen.findByTestId('training');
    await userEvent.click(screen.getByRole('button', { name: 'Supprimer memo 4.m4a' }));
    const dialog = await screen.findByRole('alertdialog');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Supprimer' }));
    await waitFor(() => expect(calls.some((call) => call.method === 'DELETE')).toBe(true));
  });
});

describe('WAV encoding', () => {
  it('writes a 16-bit mono WAV from the channels averaged', () => {
    const buffer = {
      numberOfChannels: 2,
      length: 3,
      getChannelData: (i: number) => (i === 0 ? new Float32Array([1, 0, -1]) : new Float32Array([0, 0, -1])),
    };
    const samples = mono(buffer);
    expect(Array.from(samples)).toEqual([0.5, 0, -1]);
    const wav = encodeWav(samples, 16000);
    expect(String.fromCharCode(...wav.subarray(0, 4))).toBe('RIFF');
    expect(String.fromCharCode(...wav.subarray(8, 12))).toBe('WAVE');
    const view = new DataView(wav.buffer);
    expect(view.getUint16(22, true)).toBe(1);
    expect(view.getUint32(24, true)).toBe(16000);
    expect(view.getInt16(44, true)).toBe(16384);
    expect(view.getInt16(48, true)).toBe(-32768);
    expect(wav.length).toBe(44 + 6);
  });
});
