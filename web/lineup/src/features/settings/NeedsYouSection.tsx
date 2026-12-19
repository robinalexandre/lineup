/**
 * Réglages › À toi (docs/hub-api.md §5.1): the repositories and computers whose notifications
 * stop on every device (their rows stay in Aujourd'hui), and a sound per kind of notification.
 * Kept by the hub, so every device shares them. Shown while the hub lists `needs_you`.
 */

import { useId, useState, type FormEvent } from 'react';
import { useQuery } from '@tanstack/react-query';
import { hub } from '../../api/hub';
import { NEEDS_YOU_SETTINGS_KEY, needsYouSettingsQuery, putNeedsYouSettings, type NeedsYouSettings } from '../../api/needsYou';
import { Icon } from '../../design/Icon';
import { offers } from '../../shared/assistant';
import { useOptimistic } from '../../shared/optimistic';
import { useOverview } from '../../shared/useOverview';
import { assistantErrorText, FormSection } from './AssistantParts';
import { needsYouCopy as copy } from './copy';

/** The kinds of notification whose sound is chosen here: what waits for the user. */
export const SOUND_CATEGORIES = [
  'session_prompt',
  'handoff_needs_you',
  'review_requested',
  'pr_attention',
  'run_failed',
  'deploy_waiting',
  'tool_request',
] as const;

type ListKey = 'muted_repos' | 'muted_machines';

export function NeedsYouSection() {
  const offered = offers('needs_you');
  const optimistic = useOptimistic();
  const state = useQuery({ ...needsYouSettingsQuery(hub), enabled: offered, retry: false });
  const overview = useOverview();

  if (!offered || !state.data) return null;
  const settings = state.data;
  const rows = overview.data?.data.attention ?? [];
  const known = (pick: (row: (typeof rows)[number]) => string | null | undefined) =>
    [...new Set(rows.map(pick).filter((name): name is string => !!name))].sort();

  const save = (change: Partial<NeedsYouSettings>) =>
    optimistic(
      copy.label,
      {
        key: NEEDS_YOU_SETTINGS_KEY,
        apply: (data: NeedsYouSettings) => ({ ...data, ...change }),
        send: () => putNeedsYouSettings(hub, change),
        settle: (_data: NeedsYouSettings, answer: NeedsYouSettings) => answer,
        invalidate: [['overview']],
      },
      { reason: (error) => assistantErrorText(error, copy.off) },
    );

  const setList = (key: ListKey, names: string[]) => void save({ [key]: names });

  return (
    <>
      <FormSection title={copy.title} footer={copy.footer}>
        <MutedList
          title={copy.repos}
          label={copy.repo}
          names={settings.muted_repos}
          suggestions={known((row) => row.repo)}
          onChange={(names) => setList('muted_repos', names)}
        />
        <MutedList
          title={copy.machines}
          label={copy.machine}
          names={settings.muted_machines}
          suggestions={known((row) => row.machine)}
          onChange={(names) => setList('muted_machines', names)}
        />
      </FormSection>
      <FormSection title={copy.sounds} footer={copy.soundsFooter}>
        {SOUND_CATEGORIES.filter((category) => category !== 'tool_request' || offers('mcp_server')).map((category) => (
          <SoundRow
            key={category}
            label={copy.categories[category]}
            value={settings.sounds[category] ?? 'default'}
            choices={settings.sound_choices}
            onChange={(sound) => void save({ sounds: { ...settings.sounds, [category]: sound } })}
          />
        ))}
      </FormSection>
    </>
  );
}

function MutedList({
  title,
  label,
  names,
  suggestions,
  onChange,
}: {
  title: string;
  label: string;
  names: string[];
  suggestions: string[];
  onChange: (names: string[]) => void;
}) {
  const inputId = useId();
  const listId = useId();
  const [draft, setDraft] = useState('');
  const offered = suggestions.filter((name) => !names.some((other) => other.toLowerCase() === name.toLowerCase()));

  const add = (event: FormEvent) => {
    event.preventDefault();
    const name = draft.trim();
    if (!name) return;
    onChange([...names, name]);
    setDraft('');
  };

  return (
    <div className="confidential">
      <span className="t-headline">{title}</span>
      {names.length === 0 ? (
        <p className="t-subheadline t-secondary">{copy.none}</p>
      ) : (
        <ul className="confidential__names">
          {names.map((name) => (
            <li key={name} className="confidential__name">
              <span className="t-subheadline">{name}</span>
              <button
                type="button"
                className="button button--icon"
                aria-label={copy.unmute(name)}
                title={copy.unmute(name)}
                onClick={() => onChange(names.filter((other) => other !== name))}
              >
                <Icon name="close" size={14} />
              </button>
            </li>
          ))}
        </ul>
      )}
      <form className="confidential__add" onSubmit={add}>
        <label className="visually-hidden" htmlFor={inputId}>
          {label}
        </label>
        <input
          id={inputId}
          className="form-input"
          value={draft}
          list={offered.length > 0 ? listId : undefined}
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          onChange={(event) => setDraft(event.target.value)}
        />
        {offered.length > 0 ? (
          <datalist id={listId}>
            {offered.map((name) => (
              <option key={name} value={name} />
            ))}
          </datalist>
        ) : null}
        <button type="submit" className="button" disabled={!draft.trim()}>
          {copy.mute}
        </button>
      </form>
    </div>
  );
}

function SoundRow({
  label,
  value,
  choices,
  onChange,
}: {
  label: string;
  value: string;
  choices: string[];
  onChange: (sound: string) => void;
}) {
  const id = useId();
  const known = (['default', 'none'] as const).filter((choice) => choices.includes(choice));
  return (
    <div className="form-row">
      <label htmlFor={id}>{label}</label>
      <select id={id} className="assistant__select" value={value} onChange={(event) => onChange(event.target.value)}>
        {known.map((choice) => (
          <option key={choice} value={choice}>
            {copy.sound[choice]}
          </option>
        ))}
      </select>
    </div>
  );
}
