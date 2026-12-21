/** A failed call of the Bank accounts screen in words (docs/hub-api.md §41's codes first). */

import { isHubError } from '../../api/errors';
import { commonCopy, errorMessage } from '../../shared/copy';
import { bankingCopy as copy } from './copy';

export function bankingErrorText(error: unknown, off: string = copy.off): string {
  if (!isHubError(error)) return commonCopy.error.unknown;
  switch (error.code) {
    case 'upstream':
      return copy.error.upstream;
    case 'invalid':
      return copy.error.invalid;
    case 'not_found':
    case 'disabled':
      return off;
    default:
      return errorMessage(error);
  }
}
