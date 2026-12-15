/**
 * Whether the sessions list steps aside for an open session on a wide screen (DESIGN §6.7),
 * kept on this device. Narrower than 1100 px an open session already takes the whole pane.
 */

import { localValue } from '../../shared/localValue';

export const listHidden = localValue<boolean>('lineup.sessions.listHidden', false, (raw) => (typeof raw === 'boolean' ? raw : null));
