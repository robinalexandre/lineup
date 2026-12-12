/**
 * An account as it will be once the hub takes a change (§28): what the screen shows at once,
 * before the hub's own copy replaces it (DESIGN §4.5).
 */

import type { Account, AccountChange, Calendar } from '../../api/accounts';

export function applyAccountChange(account: Account, change: AccountChange): Account {
  const next: Account = { ...account, services: { ...account.services } };
  if (change.label !== undefined) next.label = change.label;
  if (change.paused !== undefined) next.paused = change.paused;
  const services = change.services ?? {};
  if (services.mail && next.services.mail) next.services.mail = { ...next.services.mail, ...services.mail };
  if (services.contacts && next.services.contacts) next.services.contacts = { ...next.services.contacts, ...services.contacts };
  if (services.calendar && next.services.calendar) {
    const { calendars: changed, ...rest } = services.calendar;
    let calendars: Calendar[] = next.services.calendar.calendars;
    for (const entry of changed ?? []) {
      calendars = calendars.map((calendar) => {
        if (calendar.id === entry.id) {
          return {
            ...calendar,
            ...(entry.show !== undefined ? { show: entry.show } : {}),
            ...(entry.write !== undefined ? { write: entry.write } : {}),
            ...(entry.default !== undefined ? { default: entry.default } : {}),
          };
        }
        // One calendar is the default: choosing another takes it from this one.
        return entry.default ? { ...calendar, default: false } : calendar;
      });
    }
    next.services.calendar = { ...next.services.calendar, ...rest, calendars };
  }
  return next;
}
