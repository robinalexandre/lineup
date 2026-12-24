/**
 * « Mes positions » in a browser (docs/hub-api.md §2.7, §15): locked until this browser's
 * passkey is checked, the way the native app asks for Face ID or Touch ID. The last known
 * position and the stays (the moves between them included) live in this component's state
 * only, never in a cache; they go when the page is hidden, when the
 * step-up token runs out or on « Verrouiller ». Without a passkey, a domain name or WebAuthn,
 * the panel says why the history stays in the app.
 */

import { useQuery } from '@tanstack/react-query';
import { useCallback, useEffect, useState } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  getLocationHistory,
  getLocationNow,
  type LastPosition,
  type LocationHistory,
  type LocationZone,
  type Stay,
} from '../../api/location';
import { getPasskeyStatus, type PasskeyStatus } from '../../api/passkeys';
import { forgetStepUp, PasskeyCancelled, passkeysSupported, STEP_UP_MS, unlockWithPasskey } from '../../auth/passkey';
import { Icon } from '../../design/Icon';
import { agoAge, clock, dayTitle } from '../../shared/format';
import { positionsCopy as copy } from '../passkeys/copy';
import { placesCopy } from './copy';
import { distanceText, zoneAt } from './placesModel';

export const passkeyStatusQuery = () => ({
  queryKey: ['passkeys', 'me'] as const,
  queryFn: () => getPasskeyStatus(hub),
  retry: false,
  staleTime: 0,
});

/** Why the history cannot open here, or null when a passkey can unlock it. */
export function lockedReason(status: PasskeyStatus | undefined, supported: boolean): string | null {
  if (!status) return null;
  if (status.reason === 'needs_domain') return copy.needsDomain;
  if (status.reason === 'unavailable') return copy.unavailable;
  if (!supported) return copy.unsupported;
  if (!status.passkeys.some((passkey) => passkey.rp_id === status.rp_id)) {
    return status.trusted ? copy.noPasskey : copy.untrusted;
  }
  return null;
}

function localDay(date: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

function placeOf(stay: Stay): string {
  if (stay.moving) return [copy.moving, stay.distance_m !== undefined ? distanceText(stay.distance_m) : null].filter(Boolean).join(' · ');
  if (stay.zone) return stay.zone.name;
  const address = stay.address;
  if (!address) return copy.unnamed;
  const words = [address.landmark?.name, address.street, address.neighbourhood, address.town].filter(Boolean);
  return words.length > 0 ? words.join(', ') : copy.unnamed;
}

function byDay(stays: Stay[]): [string, Stay[]][] {
  const days = new Map<string, Stay[]>();
  for (const stay of stays) {
    const day = localDay(new Date(stay.end));
    days.set(day, [...(days.get(day) ?? []), stay]);
  }
  return [...days.entries()];
}

/** An older hub has no `GET /location`: the last position is then left out. */
async function lastPosition(stepUp: string): Promise<LastPosition | null> {
  try {
    return (await getLocationNow(hub, stepUp)).location.last;
  } catch {
    return null;
  }
}

export function PositionsPanel({ zones = [] }: { zones?: LocationZone[] }) {
  const statusQuery = useQuery(passkeyStatusQuery());
  const [history, setHistory] = useState<LocationHistory | null>(null);
  const [last, setLast] = useState<LastPosition | null>(null);
  const [token, setToken] = useState<string | null>(null);
  const [working, setWorking] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const lock = useCallback(() => {
    forgetStepUp();
    setToken(null);
    setHistory(null);
    setLast(null);
  }, []);

  useEffect(() => {
    if (!token) return undefined;
    const timer = window.setTimeout(lock, STEP_UP_MS);
    const hidden = () => {
      if (document.visibilityState === 'hidden') lock();
    };
    document.addEventListener('visibilitychange', hidden);
    return () => {
      window.clearTimeout(timer);
      document.removeEventListener('visibilitychange', hidden);
    };
  }, [token, lock]);

  useEffect(() => lock, [lock]);

  const failed = (caught: unknown) => {
    lock();
    if (caught instanceof PasskeyCancelled) setError(copy.cancelled);
    else if (isHubError(caught, 'no_passkey') || isHubError(caught, 'untrusted_pairing')) void statusQuery.refetch();
    else setError(copy.refused);
  };

  const unlock = async () => {
    setWorking(true);
    setError(null);
    try {
      const granted = await unlockWithPasskey(hub);
      const [page, position] = await Promise.all([getLocationHistory(hub, granted), lastPosition(granted)]);
      setToken(granted);
      setHistory(page);
      setLast(position);
    } catch (caught) {
      failed(caught);
    } finally {
      setWorking(false);
    }
  };

  const more = async () => {
    if (!token || !history?.next_to) return;
    setWorking(true);
    try {
      const page = await getLocationHistory(hub, token, { from: history.from, to: history.next_to });
      setHistory({ ...page, stays: [...history.stays, ...page.stays] });
    } catch (caught) {
      failed(caught);
    } finally {
      setWorking(false);
    }
  };

  const status = statusQuery.data;
  // An older hub, without passkeys: the history opens in the app, as before.
  const reason = statusQuery.isError ? placesCopy.positions.inApp : lockedReason(status, passkeysSupported());

  return (
    <div className="places-positions" data-testid="positions">
      <div className="places-row">
        <Icon name="lock" size={16} className="places-row__icon" />
        <div className="places-row__text">
          <p className="t-headline">{placesCopy.positions.title}</p>
          {history ? null : <p className="t-footnote t-secondary">{reason ?? (status ? copy.locked : copy.loading)}</p>}
        </div>
        {history ? (
          <button type="button" className="button button--plain" onClick={lock}>
            {copy.lock}
          </button>
        ) : null}
      </div>
      {status && !reason && !history ? (
        <button type="button" className="places-action" onClick={() => void unlock()} disabled={working} aria-busy={working || undefined}>
          {working ? <span className="pending-button__spinner" aria-hidden="true" /> : <Icon name="lock" size={14} />}
          {working ? copy.unlocking : copy.unlock}
        </button>
      ) : null}
      {error ? (
        <p className="field__error places-positions__error" role="alert">
          {error}
        </p>
      ) : null}
      {history && last ? <LastPositionRow position={last} zones={zones} /> : null}
      {history ? <StayList history={history} onMore={() => void more()} working={working} /> : null}
    </div>
  );
}

function LastPositionRow({ position, zones }: { position: LastPosition; zones: LocationZone[] }) {
  const zone = zoneAt(zones, position.latitude, position.longitude);
  const detail = [
    zone ? zone.name : copy.outside,
    agoAge(new Date(position.recorded_at)),
    position.battery !== undefined ? copy.battery(Math.round(position.battery * 100)) : null,
  ]
    .filter(Boolean)
    .join(' · ');
  return (
    <div className="places-positions__last" data-testid="last-position">
      <span className="t-body">{copy.last}</span>
      <span className="t-footnote t-secondary">{detail}</span>
    </div>
  );
}

function StayList({ history, onMore, working }: { history: LocationHistory; onMore: () => void; working: boolean }) {
  if (history.stays.length === 0) return <p className="places-positions__empty t-secondary">{copy.empty}</p>;
  return (
    <div className="places-positions__list" aria-label={placesCopy.positions.title}>
      {byDay(history.stays).map(([day, stays]) => (
        <section key={day} className="places-positions__day" aria-label={dayTitle(day)}>
          <h3 className="t-section-header">{dayTitle(day)}</h3>
          <ul>
            {stays.map((stay) => (
              <li
                key={`${stay.start}-${stay.end}`}
                className={`places-positions__stay${stay.moving ? ' places-positions__stay--moving' : ''}`}
              >
                <span className="t-body">{placeOf(stay)}</span>
                <span className="t-footnote t-secondary">
                  {[
                    copy.span(clock(new Date(stay.start)), clock(new Date(stay.end))),
                    stay.moving ? null : copy.count(stay.count),
                    !stay.moving && stay.accuracy_m !== null ? copy.accuracy(Math.round(stay.accuracy_m)) : null,
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                </span>
              </li>
            ))}
          </ul>
        </section>
      ))}
      {history.pending > 0 ? <p className="t-footnote t-secondary">{copy.pending}</p> : null}
      <p className="t-footnote t-secondary">{copy.kept(history.retention_days)}</p>
      {history.next_to ? (
        <button type="button" className="places-action" onClick={onMore} disabled={working} aria-busy={working || undefined}>
          {working ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
          {copy.more}
        </button>
      ) : null}
    </div>
  );
}
