import { describe, expect, it } from 'vitest';
import { currentPlace } from './places';

const at = (path: string, state: unknown = null) => currentPlace(path, new URLSearchParams(), state)?.id;

describe('the place of a Perso page', () => {
  it('puts a guide under the place its screen names, Recettes until it knows', () => {
    expect(at('/guide/poulet-riz-brocoli')).toBe('recipes');
    expect(at('/guide/programme-haut-du-corps', { place: 'sport' })).toBe('sport');
    expect(at('/guide/detartrer-la-machine-a-cafe', { place: 'guides' })).toBe('guides');
  });

  it('gives the week’s activity and the profile their own places', () => {
    expect(at('/activity')).toBe('activity');
    expect(at('/health/profile')).toBe('healthProfile');
  });

  it('keeps the runner and a logged session in Sport', () => {
    expect(at('/workout/programme-haut-du-corps/0')).toBe('sport');
    expect(at('/log/b314700461e0')).toBe('sport');
  });
});
