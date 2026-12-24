/**
 * The quick add line at the top of Rappels: "appeler le comptable demain 9h", read as the
 * palette's inline reminder (DESIGN §3.5), with the preview of what was understood before
 * Enter saves it.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useRef, useState, type FormEvent } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { newIdempotencyKey } from '../../api/client';
import { createReminder } from '../../api/reminders';
import type { Space } from '../../api/types';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { remindersCopy as copy } from './copy';
import { dayKey, momentValue, parseQuickAdd, ReminderText } from './remindersModel';
import { putReminder } from './useReminders';

export function QuickAdd({ space, now }: { space: Space; now: Date }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [value, setValue] = useState('');
  const [sending, setSending] = useState(false);
  const key = useRef(newIdempotencyKey());
  const hintId = useId();
  const parsed = parseQuickAdd(value, dayKey(now));
  const text = new ReminderText(now);

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    if (!parsed || sending) return;
    setSending(true);
    try {
      const { reminder } = await createReminder(
        hub,
        {
          title: parsed.title,
          on: momentValue(parsed.moment),
          until: null,
          every: null,
          times: null,
          group: null,
          details: '',
          space,
        },
        key.current,
      );
      putReminder(queryClient, reminder.id, reminder);
      key.current = newIdempotencyKey();
      setValue('');
      toast.show({ text: copy.toast.created });
    } catch (error) {
      if (!isHubError(error)) throw error;
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${errorMessage(error)}`,
        action: { label: commonCopy.retry, onClick: () => void submit(event) },
      });
    } finally {
      setSending(false);
    }
  };

  return (
    <form className="quick-add" onSubmit={submit}>
      <Icon name="plus" size={15} />
      <input
        className="quick-add__input"
        value={value}
        onChange={(event) => {
          setValue(event.target.value.slice(0, 200));
          key.current = newIdempotencyKey();
        }}
        placeholder={copy.quickAdd.placeholder}
        aria-label={copy.quickAdd.label}
        aria-describedby={hintId}
        disabled={sending}
        aria-busy={sending || undefined}
        enterKeyHint="done"
      />
      <span id={hintId} className="quick-add__preview t-caption t-secondary" aria-live="polite">
        {parsed ? copy.quickAdd.preview(text.moment(parsed.moment), parsed.title) : ''}
      </span>
    </form>
  );
}
