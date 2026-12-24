/**
 * The sheets and dialogs a Dev screen opens (Acquitter, Mettre de côté, Confier à Claude, the
 * host actions' confirmations), from its buttons, menus or keys, one at a time.
 */

import { createContext, useCallback, useContext, useMemo, useState, type ReactNode } from 'react';
import type { DraftKind, DraftMode } from '../../api/delegate';
import type { CommentBody, Deployment } from '../../api/dev';
import type { HunkRef, SessionDraftRequest } from '../../api/sessionFeedback';
import type { StartSourceInput } from '../../api/sessionsRemote';
import type { Space } from '../../api/types';
import { StartFromSourceSheet } from '../sessions/remote/entry';
import { ConfirmDialog } from './components';
import { DelegateSheet } from './DelegateSheet';
import { SessionSheet } from './SessionSheet';
import { AckSheet, AskHunkSheet, CommentSheet, DeploymentReviewSheet, EditPrSheet, ParkSheet, ReviewersSheet } from './sheets';
import { useDevActions } from './useDev';

export type DevSheet =
  | { kind: 'ack'; prId: string; ref: string; repo: string; asksDate?: boolean }
  | { kind: 'ackRun'; runId: string; title: string }
  | { kind: 'park'; prId: string; ref: string }
  | { kind: 'delegate'; about: { kind: DraftKind; id: string }; mode: DraftMode; space?: Space | undefined }
  | { kind: 'toSession'; request: SessionDraftRequest }
  | { kind: 'startSession'; source: StartSourceInput }
  | { kind: 'askHunk'; prId: string; hunk: HunkRef }
  | { kind: 'comment'; prId: string; subject: string; body: Omit<CommentBody, 'text'> }
  | { kind: 'editPr'; prId: string; ref: string; head: string; title: string; description: string | null }
  | { kind: 'reviewers'; prId: string; ref: string; head: string; reviewers: string[] }
  | { kind: 'deployReview'; deployment: Deployment; state: 'approved' | 'rejected' }
  | {
      kind: 'confirm';
      title: string;
      message?: string;
      button: string;
      destructive?: boolean;
      /** A promise keeps the dialog open, its button pending, until the host answers. */
      onConfirm: () => void | Promise<unknown>;
    };

interface DevUiValue {
  open: (sheet: DevSheet) => void;
  isOpen: boolean;
}

const DevUiContext = createContext<DevUiValue | null>(null);

export function DevUiProvider({ children }: { children: ReactNode }) {
  const [sheet, setSheet] = useState<DevSheet | null>(null);
  const [confirming, setConfirming] = useState(false);
  const actions = useDevActions();
  const close = useCallback(() => setSheet(null), []);
  const value = useMemo(() => ({ open: setSheet, isOpen: sheet !== null }), [sheet]);

  let shown: ReactNode = null;
  if (sheet) {
    switch (sheet.kind) {
      case 'ack':
        shown = (
          <AckSheet
            subject={{ kind: 'pr', id: sheet.prId, ref: sheet.ref, repo: sheet.repo }}
            asksDate={sheet.asksDate ?? false}
            actions={actions}
            onClose={close}
          />
        );
        break;
      case 'ackRun':
        shown = <AckSheet subject={{ kind: 'run', id: sheet.runId, title: sheet.title }} actions={actions} onClose={close} />;
        break;
      case 'park':
        shown = <ParkSheet id={sheet.prId} refText={sheet.ref} actions={actions} onClose={close} />;
        break;
      case 'delegate':
        shown = <DelegateSheet about={sheet.about} initialMode={sheet.mode} space={sheet.space} onClose={close} />;
        break;
      case 'toSession':
        shown = <SessionSheet request={sheet.request} onClose={close} />;
        break;
      case 'startSession':
        shown = <StartFromSourceSheet source={sheet.source} onClose={close} />;
        break;
      case 'comment':
        shown = <CommentSheet prId={sheet.prId} subject={sheet.subject} body={sheet.body} onClose={close} />;
        break;
      case 'editPr':
        shown = (
          <EditPrSheet
            prId={sheet.prId}
            refText={sheet.ref}
            head={sheet.head}
            title={sheet.title}
            description={sheet.description}
            onClose={close}
          />
        );
        break;
      case 'reviewers':
        shown = (
          <ReviewersSheet prId={sheet.prId} refText={sheet.ref} head={sheet.head} reviewers={sheet.reviewers} onClose={close} />
        );
        break;
      case 'deployReview':
        shown = <DeploymentReviewSheet deployment={sheet.deployment} state={sheet.state} onClose={close} />;
        break;
      case 'askHunk': {
        const { prId, hunk } = sheet;
        shown = (
          <AskHunkSheet
            path={hunk.path}
            onCancel={close}
            onNext={(question) =>
              setSheet({ kind: 'toSession', request: { about: { kind: 'pr', id: prId }, topic: 'hunk', hunk, question } })
            }
          />
        );
        break;
      }
      case 'confirm':
        shown = (
          <ConfirmDialog
            title={sheet.title}
            message={sheet.message}
            button={sheet.button}
            destructive={sheet.destructive ?? false}
            pending={confirming}
            onCancel={close}
            onConfirm={() => {
              const running = sheet.onConfirm();
              if (!running) {
                close();
                return;
              }
              setConfirming(true);
              void running.finally(() => {
                setConfirming(false);
                setSheet((current) => (current === sheet ? null : current));
              });
            }}
          />
        );
        break;
    }
  }

  return (
    <DevUiContext.Provider value={value}>
      {children}
      {shown}
    </DevUiContext.Provider>
  );
}

export function useDevUi(): DevUiValue {
  const value = useContext(DevUiContext);
  if (!value) throw new Error('useDevUi needs a DevUiProvider.');
  return value;
}
