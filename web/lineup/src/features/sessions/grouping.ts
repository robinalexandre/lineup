/** Whether the sessions list is the tree by computer and repo (1) or flat (0), kept on this device. */

import { localValue } from '../../shared/localValue';

export const sessionsGrouped = localValue<0 | 1>('lineup.sessions.grouped', 0, (raw) => (raw === 1 ? 1 : 0));
