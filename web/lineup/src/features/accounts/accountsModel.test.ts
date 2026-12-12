import { describe, expect, it } from 'vitest';
import type { Account } from '../../api/accounts';
import { applyAccountChange } from './accountsModel';

const account: Account = {
  id: 'a1',
  provider: 'google',
  label: 'Perso',
  address: 'sam@example.com',
  auth: 'oauth',
  source: 'app',
  paused: false,
  status: 'ok',
  error: null,
  added_at: null,
  services: {
    mail: { on: true, paused: false, access: 'read', realtime: false, send: false, send_available: true, send_why: null },
    calendar: {
      on: true,
      paused: false,
      access: 'read',
      calendars: [
        { id: 'c1', name: 'Home', color: null, show: true, write: true, can_write: true, default: true },
        { id: 'c2', name: 'Club', color: null, show: true, write: true, can_write: true, default: false },
      ],
    },
    contacts: null,
  },
};

describe('applyAccountChange', () => {
  it('shows a paused account and a mail switch as the hub will answer them', () => {
    const next = applyAccountChange(account, { paused: true, services: { mail: { send: true } } });
    expect(next.paused).toBe(true);
    expect(next.services.mail?.send).toBe(true);
    expect(account.paused).toBe(false);
  });

  it('moves the default calendar, the other one losing it', () => {
    const next = applyAccountChange(account, { services: { calendar: { calendars: [{ id: 'c2', default: true }] } } });
    expect(next.services.calendar?.calendars.map((c) => [c.id, c.default])).toEqual([
      ['c1', false],
      ['c2', true],
    ]);
  });
});
