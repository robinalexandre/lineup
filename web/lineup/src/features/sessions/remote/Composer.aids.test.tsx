/**
 * What helps to write to a session (docs/sessions.md, "From the app"): the last prompts recalled
 * with the arrow keys or a menu, a quote of the transcript's text, and dictation where the browser
 * has speech recognition. None of it sends anything by itself.
 */

import { act, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { forgetStepUp } from '../../../auth/passkey';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { promptHistory } from './composerAids';
import { commands, remoteStatus } from './testFixtures';

beforeEach(() => {
  inEnglish();
  promptHistory.clear();
});

afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

function open(): FetchCall[] {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: remoteStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    'POST /hub/v1/sessions/remote/send': { status: 201, body: { command: { ...commands[0], held: null, state: 'queued' } } },
  });
  renderApp(`/session/${SESSION_ID}`);
  return calls;
}

const box = () => screen.findByRole('textbox', { name: 'Message to the session' });

describe('the last prompts', () => {
  it('remembers a sent prompt and recalls it with the Up arrow, then comes back to the draft', async () => {
    const user = userEvent.setup();
    open();
    const field = await box();
    await user.type(field, 'First thing');
    await user.click(screen.getByRole('button', { name: 'Send' }));
    await screen.findByText('Sent. mac runs it as soon as it can.');
    expect(field).toHaveValue('');
    expect(promptHistory.get()[SESSION_ID]).toEqual(['First thing']);

    await user.type(field, 'draft');
    await user.keyboard('{Home}{ArrowUp}');
    expect(field).toHaveValue('First thing');
    await user.keyboard('{ArrowDown}');
    expect(field).toHaveValue('draft');
  });

  it('offers them in a menu that only fills the box', async () => {
    const user = userEvent.setup();
    promptHistory.set({ [SESSION_ID]: ['Run the tests', 'Explain the diff'] });
    const calls = open();
    await box();
    await user.click(await screen.findByRole('button', { name: 'Recent messages' }));
    await user.click(screen.getByRole('button', { name: 'Explain the diff' }));
    expect(await box()).toHaveValue('Explain the diff');
    expect(calls.filter((call) => call.method === 'POST')).toHaveLength(0);
  });

  it('says so when nothing was sent from here', async () => {
    const user = userEvent.setup();
    open();
    await user.click(await screen.findByRole('button', { name: 'Recent messages' }));
    expect(screen.getByText('Nothing sent from here yet.')).toBeInTheDocument();
  });
});

describe('a quote from the transcript', () => {
  it('adds the selected text to the box as a quote, and nothing is sent', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'About this:');
    const line = await screen.findByText('Europe/Paris');
    act(() => {
      window.getSelection()!.selectAllChildren(line);
      document.dispatchEvent(new Event('selectionchange'));
    });
    await user.click(await screen.findByRole('button', { name: 'Quote in message' }));
    expect(field).toHaveValue('About this:\n\n> Europe/Paris\n\n');
    expect(screen.queryByRole('button', { name: 'Quote in message' })).toBeNull();
    expect(calls.filter((call) => call.method === 'POST')).toHaveLength(0);
  });

  it('is not offered for text outside the transcript', async () => {
    open();
    const field = await box();
    act(() => {
      window.getSelection()!.selectAllChildren(field.closest('.remote-composer')!.querySelector('.remote-composer__row')!);
      document.dispatchEvent(new Event('selectionchange'));
    });
    expect(screen.queryByRole('button', { name: 'Quote in message' })).toBeNull();
  });
});

describe('dictation', () => {
  it('is not offered where the browser has no speech recognition', async () => {
    open();
    await box();
    expect(screen.queryByRole('button', { name: 'Dictate' })).toBeNull();
  });

  it('adds what was said to the box, and stops on a second press', async () => {
    const user = userEvent.setup();
    const stop = vi.fn();
    let recognizer: { onresult: (event: unknown) => void; onend: () => void; lang: string } | undefined;
    class Fake {
      lang = '';
      onresult: (event: unknown) => void = () => {};
      onend: () => void = () => {};
      constructor() {
        recognizer = this;
      }
      start() {}
      stop() {
        stop();
        this.onend();
      }
      abort() {}
    }
    vi.stubGlobal('SpeechRecognition', Fake);
    open();
    const field = await box();
    await user.type(field, 'Please');
    await user.click(await screen.findByRole('button', { name: 'Dictate' }));
    expect(recognizer?.lang).toBe('en-US');
    act(() => recognizer?.onresult({ resultIndex: 0, results: [{ isFinal: true, 0: { transcript: 'run the tests' } }] }));
    expect(field).toHaveValue('Please run the tests');
    await user.click(screen.getByRole('button', { name: 'Stop dictating' }));
    expect(stop).toHaveBeenCalled();
    expect(screen.getByRole('button', { name: 'Dictate' })).toBeInTheDocument();
  });
});
