/**
 * Réglages › Discussion principale: the chats where the assistant writes by itself and asks
 * its questions (`/main-channels`). Each configured one is a switch, the last one on stays
 * on, and the others the hub knows are shown greyed with what they need. Hidden while the
 * hub does not offer it or has a single chat configured: there is nothing to choose then.
 */

import { useId } from 'react';
import { useQuery } from '@tanstack/react-query';
import { hub } from '../../api/hub';
import { isHubError } from '../../api/errors';
import { mainChannelsQuery, setMainChannels, withChannel, type MainChannel, type MainChannels } from '../../api/mainChannels';
import { offers } from '../../shared/assistant';
import { useOptimistic } from '../../shared/optimistic';
import { assistantErrorText, FormSection } from './AssistantParts';
import { mainChannelsCopy as copy } from './copy';


export function mainChannelsErrorText(error: unknown): string {
  if (isHubError(error, 'invalid')) return copy.refused;
  return assistantErrorText(error, copy.off);
}

/** Whether there is a choice to show: two configured chats at least. */
export function hasChoice(state: MainChannels | undefined): state is MainChannels {
  return (state?.channels.filter((channel) => channel.configured).length ?? 0) >= 2;
}

export function MainChannelsSection() {
  const offered = offers('main_channels');
  const optimistic = useOptimistic();
  const query = mainChannelsQuery(hub);
  const state = useQuery({ ...query, enabled: offered, retry: false });

  if (!offered || !hasChoice(state.data)) return null;

  const current = state.data;
  const change = (channel: MainChannel, on: boolean) => {
    const wanted = withChannel(current, channel.id, on);
    return optimistic(
      channel.label,
      {
        key: query.queryKey,
        apply: (data: MainChannels) => withChannel(data, channel.id, on),
        send: () => setMainChannels(hub, wanted.main),
        settle: (_data: MainChannels, answer: MainChannels) => answer,
      },
      { retry: false, reason: mainChannelsErrorText },
    );
  };

  const onCount = state.data.channels.filter((channel) => channel.configured && channel.main).length;

  return (
    <FormSection title={copy.title} footer={copy.footer}>
      {state.data.channels.map((channel) =>
        channel.configured ? (
          <ChannelSwitch
            key={channel.id}
            channel={channel}
            locked={channel.main && onCount <= 1}
            onChange={(on) => void change(channel, on)}
          />
        ) : (
          <div key={channel.id} className="main-channel main-channel--off">
            <span className="t-headline">{channel.label}</span>
            <span className="t-subheadline">{copy.notConfigured}</span>
            {channel.missing ? <span className="t-footnote">{channel.missing}</span> : null}
          </div>
        ),
      )}
    </FormSection>
  );
}

function ChannelSwitch({ channel, locked, onChange }: { channel: MainChannel; locked: boolean; onChange: (on: boolean) => void }) {
  const id = useId();
  const reasonId = useId();
  return (
    <div className="main-channel">
      <div className="form-row form-toggle">
        <label htmlFor={id}>{channel.label}</label>
        <input
          id={id}
          type="checkbox"
          role="switch"
          checked={channel.main}
          disabled={locked}
          aria-describedby={locked ? reasonId : undefined}
          onChange={(event) => onChange(event.target.checked)}
        />
      </div>
      {locked ? (
        <p id={reasonId} className="main-channel__reason t-footnote t-secondary">
          {copy.lastOne}
        </p>
      ) : null}
      <ChannelProblemLine channel={channel} />
    </div>
  );
}

/** What went wrong with the chat and what to do, while it needs the user; an unknown state says nothing. */
function ChannelProblemLine({ channel }: { channel: MainChannel }) {
  const state = channel.problem?.state;
  const text = state ? (copy.problem as Record<string, string>)[state] : undefined;
  if (!text) return null;
  return (
    <p className="main-channel__problem t-footnote" role="status">
      {text}
    </p>
  );
}
