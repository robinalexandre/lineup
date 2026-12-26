/** A failed call of the Models screen in words (docs/hub-api.md §36's codes first). */

import { isHubError } from '../../api/errors';
import type { TestResult } from '../../api/models';
import { commonCopy, errorMessage } from '../../shared/copy';
import { modelsCopy as copy } from './copy';

export function modelsErrorText(error: unknown, off: string = copy.off): string {
  if (!isHubError(error)) return commonCopy.error.unknown;
  switch (error.code) {
    case 'exists':
      return copy.error.exists;
    case 'too_many':
      return copy.error.tooMany;
    case 'not_available':
      return copy.error.notAvailable;
    case 'answering':
      return copy.error.answering;
    case 'off':
      return copy.error.isOff;
    case 'installing':
      return copy.error.installing;
    case 'upstream':
      return copy.error.upstream;
    case 'invalid':
      // The hub says in the app's language why an address is refused, and what to type instead.
      return error.field === 'base_url' && error.detail ? error.detail : copy.error.invalid;
    case 'not_found':
    case 'disabled':
      return off;
    default:
      return errorMessage(error);
  }
}

/** A test's words and their class. A program still being installed is a wait, not a failure. */
export interface Tested {
  text: string;
  className: string;
}

export function shownTest(result: TestResult, added: boolean): Tested {
  const look = result.ok ? '' : isInstalling(result.error) ? ' models__test--waiting' : ' models__test--failed';
  return { text: testText(result, added), className: `t-footnote models__test${look}` };
}

export const isInstalling = (code: string) => code === 'installing';

/** What a test found, in words; the provider's own reason is shown as it came. `added`: the
 * model is in the list already, with its sign-in button beside the words. */
function testText(result: TestResult, added: boolean): string {
  if (result.ok) return copy.testOk;
  switch (result.error) {
    case 'refused':
      return copy.testError.refused(result.detail);
    case 'timeout':
      return copy.testError.timeout;
    case 'sign_in':
      return added ? copy.testError.sign_in_added : copy.testError.sign_in;
    case 'installing':
      return copy.testError.installing;
    case 'unavailable':
      return copy.testError.unavailable;
    case 'not_available':
      return copy.error.notAvailable;
    default:
      return result.detail || copy.testError.other;
  }
}
