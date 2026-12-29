/**
 * The assistant's card, as a contact's in a messaging app: the chat's title (its initial and
 * name, a dot when something waits) opens `/assistant`, which lists its screens, each with
 * what is there now. A screen opened from the card leads back to it, then to the chat.
 */

import { useQuery } from '@tanstack/react-query';
import { useId } from 'react';
import { Link } from 'react-router';
import type { Feature } from '../../api/about';
import { autonomyQuery } from '../../api/autonomy';
import { dreamsQuery } from '../../api/dreams';
import { followUpsQuery } from '../../api/followups';
import { hub } from '../../api/hub';
import { portraitQuery } from '../../api/portrait';
import { sentinelDevicesQuery, sentinelQuery } from '../../api/sentinel';
import { paths } from '../../app/links';
import { Icon, type IconName } from '../../design/Icon';
import { useHubImage } from '../../api/images';
import { IDENTITY_LEVEL } from '../../api/identity';
import { apiLevel, assistantName, offers, useAssistantFacePath } from '../../shared/assistant';
import type { Activity } from './activity';
import { ASSISTANT_SCREENS, cardLine, cardWaits, type AssistantScreen, type CardPages } from './cardLines';
import { chatCopy } from './copy';
import '../settings/settings.css';
import './chat.css';

const FEATURE: Record<AssistantScreen, Feature> = {
  portrait: 'portrait',
  dreams: 'dreams',
  followUps: 'followups',
  sentinel: 'sentinel',
  approvals: 'autonomy',
};

const PATH: Record<AssistantScreen, () => string> = {
  portrait: paths.portrait,
  dreams: paths.dreams,
  followUps: paths.followUps,
  sentinel: paths.sentinel,
  approvals: paths.approvals,
};

const ICON: Record<AssistantScreen, IconName> = {
  portrait: 'portrait',
  dreams: 'moon',
  followUps: 'reply',
  sentinel: 'lock',
  approvals: 'seal',
};

/** What a screen opened from the card shows as its way back (`location.state.back`). */
export interface BackState {
  back: { to: string; label: string };
}

/** The pages behind the card's lines, each read only while the hub serves its feature. */
function useCardPages(): CardPages {
  const on = (screen: AssistantScreen) => offers(FEATURE[screen]);
  const portrait = useQuery({ ...portraitQuery(hub), enabled: on('portrait') });
  const dreams = useQuery({ ...dreamsQuery(hub), enabled: on('dreams') });
  const followUps = useQuery({ ...followUpsQuery(hub), enabled: on('followUps') });
  const sentinel = useQuery({ ...sentinelQuery(hub), enabled: on('sentinel') });
  const devices = useQuery({ ...sentinelDevicesQuery(hub), enabled: on('sentinel') });
  const autonomy = useQuery({ ...autonomyQuery(hub), enabled: on('approvals') });
  return {
    portrait: portrait.data,
    dreams: dreams.data,
    followUps: followUps.data?.followups,
    sentinel: sentinel.data,
    devices: devices.data?.devices,
    autonomy: autonomy.data,
  };
}

/**
 * The assistant's face: the picture the user chose, else its initial (the sparkles without a
 * name). With an `activity` it moves a little with what the assistant does: the disc and a ring
 * around it are what move, so any picture and the initial behave alike (chat.css).
 */
export function AssistantAvatar({ size = 28, image, activity = 'idle' }: { size?: number; image?: string | null; activity?: Activity }) {
  const chosen = useAssistantFacePath();
  const path = image === undefined ? chosen : image;
  const { url } = useHubImage(path);
  const initial = assistantName().trim().charAt(0).toUpperCase();
  return (
    <span
      className="assistant-avatar"
      style={{ width: size, height: size, fontSize: size * 0.45 }}
      data-activity={activity === 'idle' ? undefined : activity}
      aria-hidden="true"
    >
      <span className="assistant-avatar__disc">
        {url ? <img className="assistant-avatar__face" src={url} alt="" /> : initial || <Icon name="sparkles" size={Math.round(size * 0.45)} />}
      </span>
    </span>
  );
}

/** The chat's title: the assistant's face and name, a dot when something waits, the card one click away. */
export function AssistantCardTitle({ activity = 'idle' }: { activity?: Activity }) {
  const waits = cardWaits(useCardPages());
  const copy = chatCopy.profile;
  return (
    <Link
      className="chat__who"
      to={paths.assistantCard()}
      aria-label={waits ? `${copy.title}, ${copy.waits}` : copy.title}
      data-testid="assistant-card-title"
    >
      <span className="chat__who-face">
        <AssistantAvatar size={26} activity={activity} />
        {waits ? <span className="chat__who-dot" /> : null}
      </span>
      <span className="t-headline">{assistantName()}</span>
      <Icon name="chevronRight" size={12} />
    </Link>
  );
}

export function AssistantCardScreen() {
  const pages = useCardPages();
  const titleId = useId();
  const copy = chatCopy.profile;
  const screens = ASSISTANT_SCREENS.filter((screen) => offers(FEATURE[screen]));
  const back: BackState = { back: { to: paths.assistantCard(), label: copy.title } };
  return (
    <section className="settings assistant assistant-card" aria-labelledby={titleId}>
      <Link className="button button--plain settings__back" to={paths.chat()}>
        <Icon name="back" size={14} />
        {copy.back}
      </Link>
      <header className="assistant-card__head">
        <AssistantAvatar size={88} />
        <h1 className="t-title2" id={titleId}>
          {assistantName()}
        </h1>
      </header>
      {apiLevel() >= IDENTITY_LEVEL ? (
        <div className="form-card">
          <Link className="assistant-row assistant-card__row" to={paths.assistantIdentity()} data-testid="card-identity">
            <Icon name="portrait" size={17} />
            <span className="assistant-row__text">
              <span className="t-body">{copy.identity}</span>
            </span>
            <Icon name="chevronRight" size={14} />
          </Link>
        </div>
      ) : null}
      {screens.length > 0 ? (
        <div className="form-card">
          {screens.map((screen) => {
            const line = cardLine(screen, pages);
            return (
              <Link key={screen} className="assistant-row assistant-card__row" to={PATH[screen]()} state={back} data-testid={`card-${screen}`}>
                <Icon name={ICON[screen]} size={17} />
                <span className="assistant-row__text">
                  <span className="t-body">{copy.rows[screen]}</span>
                  {line ? <span className={`t-footnote ${line.waits ? 'assistant-card__waits' : 't-secondary'}`}>{line.text}</span> : null}
                </span>
                {line?.waits ? <span className="chat__who-dot chat__who-dot--inline" aria-label={copy.waits} /> : null}
                <Icon name="chevronRight" size={14} />
              </Link>
            );
          })}
        </div>
      ) : null}
    </section>
  );
}
