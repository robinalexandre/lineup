/**
 * "New", in the toolbar of every screen: what the user can add, whatever screen they are on
 * (the native `ComposeMenu`). Each entry opens its feature's own form through `?new=`.
 */

import { useNavigate } from 'react-router';
import type { Feature } from '../api/about';
import type { Scope } from '../api/types';
import { paths } from '../app/links';
import { Menu, type MenuItem } from '../design/Menu';
import { offers } from '../shared/assistant';
import { shellCopy } from './copy';

export function ComposeMenu({ scope, compact }: { scope: Scope; compact: boolean }) {
  const navigate = useNavigate();
  const entry = (feature: Feature | null, label: string, icon: MenuItem['icon'], to: string): MenuItem[] =>
    feature === null || offers(feature) ? [{ label, icon, onSelect: () => void navigate(to) }] : [];
  const personal = scope !== 'pro';
  const items = [
    ...entry('reminders', shellCopy.compose.reminder, 'reminders', paths.newReminder(scope === 'pro' ? 'pro' : 'perso')),
    ...(personal ? entry('meals', shellCopy.compose.mealPhoto, 'camera', paths.meals(null, 'photo')) : []),
    ...(personal ? entry('meals', shellCopy.compose.mealText, 'meals', paths.meals(null, 'text')) : []),
    ...(scope !== 'perso' ? entry('handoffs', shellCopy.compose.handoff, 'handoffs', paths.newHandoff()) : []),
    ...entry(null, shellCopy.compose.timer, 'timers', paths.newTimer()),
  ];
  return <Menu label={shellCopy.compose.title} items={items} trigger={{ icon: 'plus', text: compact ? undefined : shellCopy.compose.title }} />;
}
