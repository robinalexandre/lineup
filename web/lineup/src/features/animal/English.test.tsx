import { screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date('2026-11-26T14:35:00Z'));
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('Animal translation in English', () => {
  it('draws the training and the recordings with no French left', async () => {
    signIn();
    mockFetch({
      'GET /hub/v1/overview': { body: fixtures.overview },
      'GET /hub/v1/animal-translation': { body: fixtures.animalTranslation },
    });
    renderApp('/animal-translation');
    expect(await screen.findByRole('heading', { level: 1, name: /Animal translation/ })).toHaveTextContent('beta');
    const main = document.querySelector('main')!;
    expect(await screen.findByTestId('training')).toHaveTextContent('Not trained yet');
    expect(screen.getByTestId('training-count')).toHaveTextContent('4 recordings so far, at least 2 more to add');
    expect(frenchLeft(main, dataStrings(fixtures.animalTranslation, fixtures.overview))).toEqual([]);
  });
});
