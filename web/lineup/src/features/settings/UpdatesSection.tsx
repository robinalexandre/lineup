/**
 * Réglages › Mises à jour (`/updates`, docs/updates.md): ask each time, automatic or never,
 * the version the server runs, the newest release with what is new, and Install. Shown only
 * on a hub of API level 2 (docs/compat.md); an older one, or a `404`, shows nothing.
 */

import { useId, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { hub } from '../../api/hub';
import { isHubError } from '../../api/errors';
import {
  MODES,
  UPDATES_LEVEL,
  installUpdate,
  isMode,
  setUpdateMode,
  updatesQuery,
  type UpdateMode,
  type UpdateStatus,
  type Updates,
} from '../../api/updates';
import { apiLevel } from '../../shared/assistant';
import { parseInstant, relativeDay, spokenTime } from '../../shared/format';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { assistantErrorText, FormSection } from './AssistantParts';
import { updatesCopy as copy } from './copy';
import { PendingButton } from '../../design/PendingButton';

export function updatesErrorText(error: unknown): string {
  if (isHubError(error) && error.body?.code === 'daily_limit') return copy.dailyLimitNow;
  if (isHubError(error) && ['not_latest', 'busy', 'not_set_up'].includes(String(error.body?.code))) return copy.refused;
  return assistantErrorText(error, copy.off);
}

/** "demain à 14 h 30": a time the server gave, in the reader's day and clock. */
export function retryWhen(instant: string | null | undefined, now: Date = new Date()): string | null {
  const date = parseInstant(instant);
  if (!date) return null;
  return copy.when(relativeDay(date, now), spokenTime(date.getHours(), date.getMinutes()));
}

/** Why the last try did not end in `done`, in plain words; null when the server gave no reason it knows. */
export function updateReason(status: UpdateStatus | null | undefined, now: Date = new Date()): string | null {
  if (!status || status.state === 'done' || !status.reason) return null;
  if (status.reason === 'daily_limit') {
    const retry = parseInstant(status.retry_at);
    if (!retry) return copy.dailyLimitNow;
    // Past that time it may be tried again: only why it was not, then.
    if (retry <= now) return copy.reasons.daily_limit ?? null;
    return copy.dailyLimit(retryWhen(status.retry_at, now)!);
  }
  return copy.reasons[status.reason] ?? null;
}

/** While the daily limit holds: when Install works again. */
function limitedUntil(updates: Updates, now: Date): Date | null {
  const date = parseInstant(updates.retry_at);
  return date && date > now ? date : null;
}

export function UpdatesSection() {
  const offered = apiLevel() >= UPDATES_LEVEL;
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const query = updatesQuery(hub);
  const state = useQuery({ ...query, enabled: offered, retry: false });
  const [working, setWorking] = useState(false);
  const selectId = useId();

  if (!offered || !state.data) return null;
  const updates = state.data;

  const choose = (mode: UpdateMode) => {
    const before = updates.mode;
    return optimistic(
      copy.title,
      {
        key: query.queryKey,
        apply: (data: Updates): Updates => ({ ...data, mode }),
        send: () => setUpdateMode(hub, mode),
        settle: (_data, answer) => answer,
        rollback: (data) => ({ ...data, mode: before }),
      },
      { reason: updatesErrorText },
    );
  };

  const install = async (version: string) => {
    setWorking(true);
    try {
      queryClient.setQueryData(query.queryKey, await installUpdate(hub, version));
      toast.show({ text: copy.installed });
    } catch (error) {
      toast.show({ text: updatesErrorText(error) });
    } finally {
      setWorking(false);
    }
  };

  const status = updates.status;
  const said = status?.version ? copy.status[status.state]?.(status.version) : undefined;
  const why = said ? updateReason(status) : null;
  const limited = limitedUntil(updates, new Date());
  const installLabel = working || updates.installing ? copy.installing : limited ? copy.installFrom(retryWhen(updates.retry_at)!) : copy.install;

  return (
    <FormSection title={copy.title} footer={copy.footer}>
      <div className="form-row">
        <label htmlFor={selectId}>{copy.mode}</label>
        <select
          id={selectId}
          className="assistant__select"
          value={isMode(updates.mode) ? updates.mode : 'ask'}
          onChange={(event) => void choose(event.target.value as UpdateMode)}
        >
          {MODES.map((mode) => (
            <option key={mode} value={mode}>
              {copy.modes[mode]}
            </option>
          ))}
        </select>
      </div>
      <div className="update">
        <p className="t-subheadline">{copy.current(updates.current)}</p>
        {updates.latest ? (
          <>
            <p className="t-headline">{copy.latest(updates.latest.version)}</p>
            {updates.latest.notes.length > 0 ? (
              <ul className="update__notes t-subheadline">
                {updates.latest.notes.map((line) => (
                  <li key={line}>{line}</li>
                ))}
              </ul>
            ) : null}
            {updates.installable ? (
              <PendingButton
                pending={working}
                expecting="long"
                disabled={updates.installing || limited !== null}
                onClick={() => void install(updates.latest!.version)}
              >
                {installLabel}
              </PendingButton>
            ) : (
              <p className="t-footnote t-secondary">{copy.byHand}</p>
            )}
          </>
        ) : (
          <p className="t-subheadline t-secondary">{copy.upToDate}</p>
        )}
        {said ? <p className="t-footnote t-secondary">{why ? `${said} ${why}` : said}</p> : null}
      </div>
    </FormSection>
  );
}
