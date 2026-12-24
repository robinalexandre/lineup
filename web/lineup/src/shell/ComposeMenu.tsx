/**
 * "New", in the toolbar of every screen (a round button over a phone's Today and hubs): what the
 * user can add, whatever screen they are on (the native `ComposeMenu`), the current place's own
 * first. Each entry opens its feature's own form through `?new=`.
 */

import { useNavigate } from 'react-router';
import type { Feature } from '../api/about';
import type { Scope } from '../api/types';
import { paths } from '../app/links';
import { Menu, type MenuItem } from '../design/Menu';
import { useRemoteStatus } from '../features/sessions/remote/queries';
import { offers } from '../shared/assistant';
import { shellCopy } from './copy';
import type { Place, PlaceId } from './places';

export function ComposeMenu({ scope, place, compact }: { scope: Scope; place: Place | undefined; compact: boolean }) {
  const navigate = useNavigate();
  const sessions = Boolean(useRemoteStatus().data);
  const entry = (
    feature: Feature | null,
    label: string,
    icon: MenuItem['icon'],
    places: PlaceId[],
    open: () => void,
  ) => (feature === null || offers(feature) ? [{ places, item: { label, icon, onSelect: open } }] : []);
  const to = (path: string) => () => void navigate(path);
  // A place that belongs to a space offers that space's entries, whatever the picker says.
  const personal = (place?.space ?? scope) !== 'pro';
  const work = (place?.space ?? scope) !== 'perso';
  const entries = [
    ...entry(
      'reminders',
      shellCopy.compose.reminder,
      'reminders',
      ['proReminders', 'persoReminders'],
      to(paths.newReminder(place?.space ?? (scope === 'pro' ? 'pro' : 'perso'))),
    ),
    ...(personal ? entry('meals', shellCopy.compose.mealPhoto, 'camera', ['meals'], to(paths.meals(null, 'photo'))) : []),
    ...(personal ? entry('meals', shellCopy.compose.mealText, 'meals', ['meals'], to(paths.meals(null, 'text'))) : []),
    ...(work ? entry('handoffs', shellCopy.compose.handoff, 'handoffs', ['handoffs'], to(paths.newHandoff())) : []),
    ...(work && sessions
      ? entry('sessions', shellCopy.compose.session, 'sessions', ['sessions'], () => void navigate(paths.sessions(), { state: { newSession: true } }))
      : []),
    ...(place?.space === 'pro' ? [] : entry(null, shellCopy.compose.timer, 'timers', ['timers'], to(paths.newTimer()))),
  ];
  const here = (candidate: (typeof entries)[number]) => (place && candidate.places.includes(place.id) ? 0 : 1);
  const items = entries.sort((a, b) => here(a) - here(b)).map((candidate) => candidate.item);
  return <Menu label={shellCopy.compose.title} items={items} trigger={{ icon: 'plus', text: compact ? undefined : shellCopy.compose.title }} />;
}
