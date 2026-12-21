/**
 * Restarting the server from the app (docs/hub-api.md §2.8, `POST /restart`): confirmed first,
 * then said in a toast. Shared by the Features screen's banner and the bank setup.
 */

import { useState } from 'react';
import { restartServer } from '../../api/features';
import { hub } from '../../api/hub';
import { ConfirmDialog } from '../../design/Dialog';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { assistantErrorText } from './AssistantParts';
import { featuresCopy as copy } from './copy';

export function useServerRestart({ onStarted }: { onStarted?: () => void } = {}) {
  const toast = useToast();
  const [confirming, setConfirming] = useState(false);
  const restart = async () => {
    setConfirming(false);
    try {
      await restartServer(hub);
      toast.show({ text: copy.restart.started });
      onStarted?.();
    } catch (error) {
      toast.show({ text: assistantErrorText(error, copy.restart.failed) });
    }
  };
  const dialog = confirming ? (
    <ConfirmDialog
      title={copy.restart.confirmTitle}
      message={copy.restart.confirmMessage}
      confirm={copy.restart.action}
      cancel={commonCopy.cancel}
      destructive={false}
      onConfirm={() => void restart()}
      onCancel={() => setConfirming(false)}
    />
  ) : null;
  return { ask: () => setConfirming(true), dialog };
}
