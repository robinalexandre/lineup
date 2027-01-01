import { act, render } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { attachedScreen, contextOf, screenName, useDeclaredContext, useScreenContext, type Declared } from './screenContext';

describe('what a screen tells the chat opened over it', () => {
  it('names a screen after its place, the same for both spaces', () => {
    expect(screenName('today')).toBe('today');
    expect(screenName('proReminders')).toBe('reminders');
    expect(screenName('persoBanking')).toBe('banking');
    expect(screenName('pullRequests')).toBe('pull_requests');
    expect(screenName('')).toBe('app');
    expect(screenName('42!')).toBe('app');
  });

  it('sends the name alone for a screen that declares nothing', () => {
    expect(contextOf('today', null)).toEqual({ screen: 'today' });
    expect(attachedScreen('today', 'Aujourd’hui', null)).toEqual({ context: { screen: 'today' }, label: 'Aujourd’hui' });
  });

  it('sends the item and the state as references', () => {
    const shown: Declared = {
      item: { type: 'reminder', id: 'r-12', title: '  Call\n Jo  ' },
      state: { filter: 'today', selection: ['r-12', 'r-13'], day: null },
    };
    expect(contextOf('reminders', shown)).toEqual({
      screen: 'reminders',
      item: { type: 'reminder', id: 'r-12', title: 'Call Jo' },
      state: { filter: 'today', selection: ['r-12', 'r-13'] },
    });
    expect(attachedScreen('reminders', 'Rappels', shown).label).toBe('Rappels · Call Jo');
  });

  it('leaves out what is not a reference: a sentence, an id with spaces, a long title’s end', () => {
    const context = contextOf('mails', {
      item: { type: 'email', id: 'two words', title: 'Hello' },
      state: { filter: 'send an email to sam', Tab: 'x', selection: ['ok', 'not ok'], long: 'x'.repeat(65) },
    });
    expect(context).toEqual({ screen: 'mails', state: { selection: ['ok'] } });
    expect(contextOf('mails', { item: { type: 'email', id: '42', title: 'x'.repeat(300) } }).item?.title).toHaveLength(200);
  });

  it.each(['settings', 'payments', 'accounts', 'models', 'passkeys', 'pairing', 'devices', 'tools', 'security'])(
    'sends only the name of %s, whatever it declared',
    (screen) => {
      const shown: Declared = { item: { type: 'card', id: 'c1', title: '4111 1111 1111 1111' }, state: { tab: 'keys' } };
      expect(contextOf(screen, shown)).toEqual({ screen });
    },
  );

  it('holds what the mounted screen declares, and nothing once it is gone', () => {
    let seen: Declared | null = null;
    const Reader = () => {
      seen = useDeclaredContext();
      return null;
    };
    const Screen = ({ id }: { id: string }) => {
      useScreenContext({ item: { type: 'watch', id } });
      return null;
    };
    const view = render(
      <>
        <Reader />
        <Screen id="w1" />
      </>,
    );
    expect(seen).toEqual({ item: { type: 'watch', id: 'w1' } });
    view.rerender(
      <>
        <Reader />
        <Screen id="w2" />
      </>,
    );
    expect(seen).toEqual({ item: { type: 'watch', id: 'w2' } });
    act(() => view.rerender(<Reader />));
    expect(seen).toBeNull();
  });
});
