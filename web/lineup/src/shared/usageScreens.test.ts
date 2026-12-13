import { describe, expect, it } from 'vitest';
import { slug } from './usage';
import { screenOf } from './usageScreens';

describe('screenOf', () => {
  it('names the kind of screen, never the item opened', () => {
    expect(screenOf('/pr/gh-123')).toBe('pull_requests');
    expect(screenOf('/pr')).toBe('pull_requests');
    expect(screenOf('/reminder/abc')).toBe('reminders');
    expect(screenOf('/session/0a1b/rights')).toBe('sessions');
    expect(screenOf('/note/some-note-title')).toBe('knowledge');
    expect(screenOf('/meals/2026-12-13')).toBe('meals');
    expect(screenOf('/watch/w1')).toBe('watches');
  });

  it('keeps Réglages pages apart and leaves unknown paths out', () => {
    expect(screenOf('/settings')).toBe('settings');
    expect(screenOf('/settings/sentinel')).toBe('settings.sentinel');
    expect(screenOf('/settings/usage')).toBe('settings.usage');
    expect(screenOf('/settings/nothing-here')).toBeNull();
    expect(screenOf('/pair')).toBeNull();
    expect(screenOf('/connectors/callback')).toBeNull();
    expect(screenOf('/something-with-an-id-abc123')).toBeNull();
    expect(screenOf('/')).toBeNull();
  });

  it('only produces names the hub accepts', () => {
    for (const path of ['/today', '/pr/1', '/settings/mail-send', '/settings/features', '/repos/acct', '/log/1']) {
      const name = screenOf(path);
      expect(name).not.toBeNull();
      expect(slug(name!)).toBe(name);
    }
  });
});
