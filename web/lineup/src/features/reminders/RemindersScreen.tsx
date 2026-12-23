/**
 * Rappels (DESIGN §6.5): the list of a space (Maintenant, À venir, Expirés, Terminés folded,
 * grouped), with the selected reminder beside it. `/reminder?space=pro|perso` is the list,
 * `/reminder/<id>` (`hub://reminder/<id>`) the same screen with that reminder open.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useMemo, useState } from 'react';
import { useLocation, useNavigate, useParams, useSearchParams } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { getReminder, type Reminder } from '../../api/reminders';
import type { Space } from '../../api/types';
import { paths } from '../../app/links';
import { ConfirmDialog } from '../../design/Dialog';
import { Banner, EmptyState, FreshnessChip, ListDetail, ListSection, SkeletonRow } from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { bannerText } from '../../shared/freshness';
import { useNow } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { notesErrorMessage } from '../../shared/notesErrors';
import { useScope } from '../../shared/scope';
import { useToast } from '../../shared/toast';
import { useNewParam } from '../../shared/useNewParam';
import { PlaceIntro } from '../../shell/PlaceIntro';
import { reminderMessage, type AssistantDraft } from '../assistant/message';
import { SendToAssistantDialog } from '../assistant/SendToAssistantDialog';
import { remindersCopy as copy } from './copy';
import { QuickAdd } from './QuickAdd';
import { ReminderDetail } from './ReminderDetail';
import { ReminderFormDialog } from './ReminderFormDialog';
import { ReminderRow } from './ReminderRow';
import {
  reminderOffer,
  reminderSections,
  ReminderText,
  repeats,
  type ReminderGroup,
  type SectionKind,
} from './remindersModel';
import { SnoozeDialog } from './SnoozeDialog';
import { useReminders } from './useReminders';
import './reminders.css';

type Prompt =
  | { kind: 'new' }
  | { kind: 'edit'; reminder: Reminder }
  | { kind: 'snooze'; reminder: Reminder }
  | { kind: 'stop'; reminder: Reminder }
  | { kind: 'assistant'; draft: AssistantDraft };

function spaceOf(value: unknown): Space | null {
  return value === 'pro' || value === 'perso' ? value : null;
}

export function RemindersScreen() {
  const { id } = useParams();
  const [search] = useSearchParams();
  const location = useLocation();
  const navigate = useNavigate();
  const toast = useToast();
  const { scope } = useScope();
  const now = useNow(30_000);
  const store = useReminders();
  const { reminders, readOnly, actions, query, data } = store;
  const [prompt, setPrompt] = useState<Prompt | null>(null);
  const [showsPast, setShowsPast] = useState(false);

  const listed = id ? reminders.find((r) => r.id === id) : undefined;
  // A deep link to a reminder the list does not hold (a closed one past 60 days).
  const single = useQuery({
    queryKey: ['reminder', id],
    queryFn: () => getReminder(hub, id!),
    enabled: Boolean(id) && query.isSuccess && !listed && !data?.reminders.some((r) => r.id === id),
    retry: false,
  });
  const selected = listed ?? (single.data?.reminder.id === id ? single.data?.reminder : undefined);

  const stateSpace = spaceOf((location.state as { space?: unknown } | null)?.space);
  const space: Space | null =
    spaceOf(search.get('space')) ?? stateSpace ?? selected?.space ?? (scope === 'all' ? null : scope);

  // A deep link carries no space: once the reminder is known, the sidebar learns its space.
  useEffect(() => {
    if (id && selected && !stateSpace) {
      void navigate(`${location.pathname}${location.search}`, { replace: true, state: { space: selected.space } });
    }
  }, [id, selected, stateSpace, navigate, location.pathname, location.search]);

  // "Introuvable : …", then the list (DESIGN §10).
  useEffect(() => {
    if (single.error && isHubError(single.error, 'not_found')) {
      toast.show({ text: errorMessage(single.error) });
      void navigate(space ? paths.reminders(space) : paths.reminders('perso'), { replace: true });
    }
  }, [single.error, toast, navigate, space]);

  const text = useMemo(() => new ReminderText(now), [now]);
  const shown = useMemo(() => reminders.filter((r) => space === null || r.space === space), [reminders, space]);
  const sections = useMemo(() => reminderSections(shown), [shown]);
  const backTo = paths.reminders(space ?? selected?.space ?? 'perso');
  const title = space ? copy.titleIn(space === 'pro' ? commonCopy.space.pro : commonCopy.space.perso) : copy.title;

  const target = (): Reminder | undefined => {
    const focused = focusedRowId('reminder');
    return (focused ? reminders.find((r) => r.id === focused) : undefined) ?? selected;
  };

  useScreenKeys(({ key, mod, shift }) => {
    if (mod && !shift && key === 'z') return actions.undoLast();
    if (readOnly) return false;
    if (!mod && key === 'n') {
      setPrompt({ kind: 'new' });
      return true;
    }
    const reminder = target();
    if (!reminder) return false;
    const offer = reminderOffer(reminder, text, readOnly);
    if (!mod && key === 'e') {
      if (offer.complete) actions.complete(reminder);
      else if (offer.restore) actions.restore(reminder);
      return true;
    }
    if (!mod && key === 's' && offer.snooze) {
      setPrompt({ kind: 'snooze', reminder });
      return true;
    }
    if ((mod && key === 'Backspace') || (!mod && key === 'Delete')) {
      if (offer.delete) actions.delete(reminder);
      return true;
    }
    return false;
  });

  useNewParam(Boolean(data) && !readOnly, () => setPrompt({ kind: 'new' }));
  const ask = (next: Prompt) => setPrompt(next);
  const close = () => setPrompt(null);

  const notes = data?.sources.notes;
  const freshness = notes ? { source: 'notes' as const, value: notes } : null;
  const stale = freshness ? bannerText(freshness, now) : null;
  const failure =
    query.error && isHubError(query.error) && query.error.code !== 'offline' && data
      ? notesErrorMessage(query.error, query.dataUpdatedAt)
      : null;

  const rows = (group: ReminderGroup, header: string | null) =>
    group.reminders.map((reminder) => (
      <ReminderRow
        key={reminder.id}
        reminder={reminder}
        text={text}
        showsSpace={space === null}
        groupHeader={header}
        selected={reminder.id === id}
        readOnly={readOnly}
        onToggle={() => {
          if (reminder.state === 'past') actions.restore(reminder);
          else if (reminderOffer(reminder, text, readOnly).complete) actions.complete(reminder);
        }}
      />
    ));

  const sectionTitle: Record<SectionKind, string> = {
    now: copy.section.now,
    later: copy.section.later,
    expired: copy.section.expired,
  };

  let body;
  if (!data) {
    if (query.error && isHubError(query.error)) {
      body = (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {query.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(query.error)}
        </EmptyState>
      );
    } else {
      body = (
        <div aria-busy="true">
          <ListSection title={copy.section.now}>
            {Array.from({ length: 5 }, (_, index) => (
              <SkeletonRow key={index} seed={index} />
            ))}
          </ListSection>
        </div>
      );
    }
  } else {
    body = (
      <>
        {sections.open.length === 0 ? (
          <EmptyState action={readOnly ? undefined : { label: copy.new, onClick: () => ask({ kind: 'new' }) }}>
            {copy.empty}
          </EmptyState>
        ) : null}
        {sections.open.map((section) => {
          const showsGroups = section.groups.length > 1;
          return (
            <section key={section.kind} className="reminders-section" aria-labelledby={`reminders-${section.kind}`}>
              <h2 className="reminders-section__title t-section-header" id={`reminders-${section.kind}`}>
                <span>{sectionTitle[section.kind]}</span>
                <span className="reminders-section__count" aria-label={copy.count(section.count)}>
                  {section.count}
                </span>
              </h2>
              {section.groups.map((group) => (
                <div key={group.key} className="reminders-group">
                  {showsGroups ? (
                    <h3 className="reminders-group__title">
                      <Icon name={group.icon === 'machine' ? 'laptop' : group.icon === 'general' ? 'tray' : group.icon} size={13} />
                      {group.name}
                    </h3>
                  ) : null}
                  <ul className="list-section__rows">{rows(group, showsGroups ? group.key : null)}</ul>
                </div>
              ))}
              {section.kind === 'expired' ? <p className="reminders-section__footer t-subheadline">{copy.section.expiredFooter}</p> : null}
            </section>
          );
        })}
        {sections.past.length > 0 ? (
          <section className="reminders-section" aria-labelledby="reminders-past">
            <h2 className="reminders-section__title t-section-header" id="reminders-past">
              <button
                type="button"
                className="reminders-fold"
                aria-expanded={showsPast}
                aria-controls="reminders-past-rows"
                onClick={() => setShowsPast((open) => !open)}
              >
                <span>{copy.section.past}</span>
                <span className="reminders-section__count" aria-label={copy.count(sections.past.length)}>
                  {sections.past.length}
                </span>
                <Icon name={showsPast ? 'chevronDown' : 'chevronRight'} size={11} />
              </button>
            </h2>
            {showsPast ? (
              <ul className="list-section__rows" id="reminders-past-rows">
                {rows({ key: 'past', name: '', icon: 'general', reminders: sections.past }, null)}
              </ul>
            ) : null}
          </section>
        ) : null}
        {freshness ? (
          <footer className="reminders-footer">
            <FreshnessChip freshness={freshness} now={now} />
          </footer>
        ) : null}
      </>
    );
  }

  const list = (
    <div className="reminders" data-list>
      <header className="reminders__header">
        <h1 className="t-title2">{title}</h1>
        <button
          type="button"
          className="button button--icon"
          aria-label={copy.new}
          title={`${copy.new} (N)`}
          disabled={readOnly || !data}
          onClick={() => ask({ kind: 'new' })}
        >
          <Icon name="plus" size={18} />
        </button>
      </header>
      {data && !readOnly ? <QuickAdd space={space ?? (scope === 'all' ? 'perso' : scope)} now={now} /> : null}
      {failure || stale ? (
        <div className="reminders__banners">
          {failure ? (
            <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
              {failure}
            </Banner>
          ) : null}
          {stale && !failure ? (
            <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
              {stale}
            </Banner>
          ) : null}
        </div>
      ) : null}
      {body}
    </div>
  );

  const detail = selected ? (
    <ReminderDetail
      reminder={selected}
      text={text}
      readOnly={readOnly}
      onComplete={() => {
        actions.complete(selected);
        // A one-off just marked done leaves the screen, as it leaves the list.
        if (!repeats(selected)) void navigate(backTo, { state: { space: selected.space } });
      }}
      onRestore={() => actions.restore(selected)}
      onSnooze={() => ask({ kind: 'snooze', reminder: selected })}
      onEdit={() => ask({ kind: 'edit', reminder: selected })}
      onMove={() => void actions.move(selected)}
      onStop={() => ask({ kind: 'stop', reminder: selected })}
      onSendToAssistant={() => ask({ kind: 'assistant', draft: reminderMessage(selected, text) })}
      onDelete={() => {
        actions.delete(selected);
        void navigate(backTo, { state: { space: selected.space } });
      }}
    />
  ) : id && !single.error ? (
    <div aria-busy="true">
      <ListSection>
        {Array.from({ length: 4 }, (_, index) => (
          <SkeletonRow key={index} seed={index + 2} />
        ))}
      </ListSection>
    </div>
  ) : (
    <PlaceIntro />
  );

  return (
    <>
      <ListDetail list={list} detail={detail} hasSelection={Boolean(id)} backTo={backTo} backLabel={title} />
      {prompt?.kind === 'new' ? (
        <ReminderFormDialog
          space={space ?? (scope === 'all' ? 'perso' : scope)}
          groups={data?.groups ?? []}
          now={now}
          onClose={close}
          onSaved={(reminder, queued) => {
            close();
            if (!queued) void navigate(paths.reminder(reminder.id), { state: { space: reminder.space } });
          }}
        />
      ) : null}
      {prompt?.kind === 'edit' ? (
        <ReminderFormDialog reminder={prompt.reminder} groups={data?.groups ?? []} now={now} onClose={close} onSaved={close} />
      ) : null}
      {prompt?.kind === 'snooze' ? (
        <SnoozeDialog
          reminder={prompt.reminder}
          text={text}
          onClose={close}
          onChoose={(target) => {
            close();
            actions.snooze(prompt.reminder, target);
          }}
        />
      ) : null}
      {prompt?.kind === 'stop' ? (
        <ConfirmDialog
          title={copy.action.stopTitle}
          message={copy.action.stopMessage(prompt.reminder.title)}
          confirm={copy.action.stopLong}
          cancel={commonCopy.cancel}
          onCancel={close}
          onConfirm={() => {
            close();
            actions.stop(prompt.reminder);
          }}
        />
      ) : null}
      {prompt?.kind === 'assistant' ? <SendToAssistantDialog kind="reminder" draft={prompt.draft} onClose={close} /> : null}
    </>
  );
}
