/**
 * « Envoyer à <assistant>… » on a reminder or a handoff with no GitHub repo (native `SendToAssistantSheet`):
 * the message it starts from, which the person reviews and may change, sent as their own words
 * (`POST /assistant/requests`, docs/hub-api.md §9.5). The assistant answers in its chat.
 */

import { useId, useRef, useState, type FormEvent } from 'react';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { sendAssistantRequest } from '../../api/assistant';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { number } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { assistantCopy as copy, type AssistantItemKind } from './copy';
import { TEXT_LIMIT, type AssistantDraft } from './message';
import './assistant.css';

export function SendToAssistantDialog({ kind, draft, onClose }: { kind: AssistantItemKind; draft: AssistantDraft; onClose: () => void }) {
  const ids = useId();
  const toast = useToast();
  const [text, setText] = useState(draft.text);
  const [sending, setSending] = useState(false);
  // One key for the dialog: a send whose answer was lost and is sent again asks once.
  const key = useRef(newIdempotencyKey());
  const trimmed = text.trim();

  const send = async (event?: FormEvent) => {
    event?.preventDefault();
    if (!trimmed || sending) return;
    setSending(true);
    try {
      await sendAssistantRequest(hub, trimmed, key.current);
      toast.show({ text: copy.sent });
      onClose();
    } catch (error) {
      if (!isHubError(error)) throw error;
      const sentence = error.code === 'disabled' ? copy.disabled : errorMessage(error);
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${sentence}`,
        action: error.code === 'disabled' ? undefined : { label: commonCopy.retry, onClick: () => void send() },
      });
    } finally {
      setSending(false);
    }
  };

  return (
    <Dialog
      title={copy.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={sending} expecting="seconds" disabled={!trimmed && !sending}>
            <Icon name="paperplane" size={14} />
            {copy.send}
          </PendingButton>
        </>
      }
    >
      <form id={`${ids}-form`} className="dialog-form" onSubmit={(event) => void send(event)} noValidate>
        <section className="form-section" aria-label={copy.message}>
          <h3 className="t-section-header form-section-title">
            <label htmlFor={`${ids}-message`}>{copy.message}</label>
          </h3>
          <div className="form-card">
            <textarea
              id={`${ids}-message`}
              className="form-input form-textarea"
              rows={8}
              maxLength={TEXT_LIMIT}
              value={text}
              onChange={(event) => setText(event.target.value)}
              data-autofocus
            />
          </div>
          <div className="t-subheadline t-secondary form-footnote assistant-footnote">
            <span>
              {copy.footnote}
              {draft.shortened ? (
                <>
                  <br />
                  {copy.shortened(kind, number(TEXT_LIMIT))}
                </>
              ) : null}
            </span>
            {text.length >= TEXT_LIMIT * 0.9 ? (
              <span className={`form-counter${text.length >= TEXT_LIMIT ? ' form-counter--full' : ''}`}>
                {copy.counter(number(text.length), number(TEXT_LIMIT))}
              </span>
            ) : null}
          </div>
        </section>
      </form>
    </Dialog>
  );
}
