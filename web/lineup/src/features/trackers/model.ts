/** What Issue trackers derives from the hub's answers, and its failures in words. */

import { isHubError } from '../../api/errors';
import { aboutStore, offers } from '../../shared/assistant';
import { assistantErrorText } from '../settings/AssistantParts';
import { trackersCopy as copy } from './copy';

/** The dev activity is on (`dev` in `/about`); an older server without trackers answers 404. */
export function trackersOffered(): boolean {
  return offers('dev');
}

export function useTrackersOffered(): boolean {
  aboutStore.use();
  return trackersOffered();
}

export function codeOf(error: unknown): string {
  if (!isHubError(error)) return 'unknown';
  const raw = error.body?.code;
  return typeof raw === 'string' ? raw : error.code;
}

export function trackerErrorText(error: unknown): string {
  switch (codeOf(error)) {
    case 'token_refused':
      return copy.accounts.tokenRefused;
    case 'upstream':
    case 'host_refused':
      return copy.add.errors.upstream;
    case 'exists':
      return copy.add.errors.exists;
    case 'too_many':
      return copy.add.errors.tooMany;
    default:
      return assistantErrorText(error, copy.off);
  }
}

/** A tracker's own URL is opened only when it is an https address. */
export function httpsUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  try {
    return new URL(url).protocol === 'https:' ? url : null;
  } catch {
    return null;
  }
}
