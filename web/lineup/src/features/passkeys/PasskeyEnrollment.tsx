/**
 * The step right after pairing a browser (docs/hub-api.md §2.7): make this browser's passkey,
 * the lock on « Mes positions », now or never. Skipping closes the hub's window at once.
 */

import { useState } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { skipEnrollment } from '../../api/passkeys';
import { createPasskey, PasskeyCancelled } from '../../auth/passkey';
import { Banner } from '../../design/components';
import { PendingButton } from '../../design/PendingButton';
import { passkeyCopy as copy } from './copy';

export function PasskeyEnrollment({ onDone }: { onDone: () => void }) {
  const [working, setWorking] = useState<'create' | 'skip' | null>(null);
  const [created, setCreated] = useState(false);
  const [closed, setClosed] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const create = async () => {
    setWorking('create');
    setError(null);
    try {
      await createPasskey(hub);
      setCreated(true);
    } catch (caught) {
      if (caught instanceof PasskeyCancelled) setError(copy.enroll.cancelled);
      else if (isHubError(caught, 'enrollment_closed')) {
        setClosed(true);
        setError(copy.enroll.closed);
      } else setError(copy.enroll.refused);
    } finally {
      setWorking(null);
    }
  };

  const skip = async () => {
    setWorking('skip');
    try {
      await skipEnrollment(hub);
    } catch {
      // The window closes by itself in a few minutes anyway.
    }
    onDone();
  };

  return (
    <div className="pairing__passkey" data-testid="passkey-step">
      <h1 className="t-large-title">{copy.enroll.title}</h1>
      <p className="pairing__help">{copy.enroll.body}</p>
      {error ? (
        <p className="field__error" role="alert">
          {error}
        </p>
      ) : null}
      {created ? (
        <>
          <Banner icon="lock">{copy.enroll.created}</Banner>
          <button type="button" className="button button--primary pairing__submit" onClick={onDone}>
            {copy.enroll.next}
          </button>
        </>
      ) : (
        <>
          {closed ? null : (
            <PendingButton className="button--primary pairing__submit" onClick={() => void create()} pending={working === 'create'} expecting="seconds" disabled={working === 'skip'}>
              {working === 'create' ? copy.enroll.creating : copy.enroll.create}
            </PendingButton>
          )}
          <PendingButton className="pairing__submit" onClick={() => void skip()} pending={working === 'skip'} disabled={working === 'create'}>
            {closed ? copy.enroll.next : copy.enroll.skip}
          </PendingButton>
          <p className="field__help">{copy.enroll.skipNote}</p>
        </>
      )}
    </div>
  );
}
