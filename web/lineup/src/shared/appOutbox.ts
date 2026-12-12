/** The app's one outbox, sent through the app's client and kept in this browser's storage. */

import { hub } from '../api/hub';
import { localStorageOutbox, Outbox, STORAGE_KEY } from './outbox';

export const outbox = new Outbox({ client: hub, storage: localStorageOutbox(STORAGE_KEY) });
