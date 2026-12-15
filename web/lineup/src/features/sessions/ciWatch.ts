/** The lines of a session's PR news (docs/hub-api.md §8.14), in the app's words. */

import type { CiWatchEvent } from '../../api/ciWatch';
import { ciWatchCopy } from './ciWatchCopy';

/** The line an event shows; names (a check, a reviewer) come from the host and are shown as text. */
export function eventLine(event: CiWatchEvent): string {
  const copy = ciWatchCopy.event;
  switch (event.kind) {
    case 'check_failed':
      return copy.check_failed(event.check ?? '');
    case 'checks_passed':
      return copy.checks_passed;
    case 'conflict':
      return copy.conflict;
    case 'merged':
      return copy.merged;
    case 'closed':
      return copy.closed;
    case 'review':
      if (event.verdict === 'approved') return copy.approved(event.author ?? '');
      if (event.verdict === 'changes_requested') return copy.changes_requested(event.author ?? '');
      return copy.commented(event.count ?? 1);
    case 'auto_send':
      return copy.auto_send(event.check ?? '', event.attempt ?? 0, event.max_attempts ?? 0);
    case 'auto_stop':
      return copy.auto_stop(ciWatchCopy.stop[event.reason ?? ''] ?? event.reason ?? '');
  }
}
