/**
 * Handoffs (DESIGN §6.6): À toi, Ouverts, Terminés (folded), grouped by repo, newest first,
 * with the selected note beside the list. `/handoff` is the list, `/handoff/<id>`
 * (`hub://handoff/<id>`) the same screen with that note open.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router';
import { isHubError } from '../../api/errors';
import { getHandoff, type Handoff } from '../../api/handoffs';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { ConfirmDialog } from '../../design/Dialog';
import {
  CreateButton,
  Banner,
  EmptyState,
  FreshnessChip,
  ItemRow,
  ListDetail,
  ListSection,
  SectionHeader,
  SkeletonRow,
  statusTone,
  type ContextPart,
} from '../../design/components';
import { commonCopy, errorMessage } from '../../shared/copy';
import { compactAge } from '../../shared/format';
import { bannerText } from '../../shared/freshness';
import { useNarrow, useNow } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { notesErrorMessage } from '../../shared/notesErrors';
import { useScope } from '../../shared/scope';
import { useToast } from '../../shared/toast';
import { useNewParam } from '../../shared/useNewParam';
import { PlaceIntro } from '../../shell/PlaceIntro';
import { handoffMessage, type AssistantDraft } from '../assistant/message';
import { SendToAssistantDialog } from '../assistant/SendToAssistantDialog';
import { handoffsCopy as copy } from './copy';
import { HandoffDetail } from './HandoffDetail';
import { HandoffEditor } from './HandoffEditor';
import {
  latestStamp,
  caseOf,
  contextParts,
  groupedIn,
  itemStatus,
  machineName,
  machineOf,
  noteDate,
  runMayStart,
  takesReply,
  type HandoffGroup,
  type HandoffSection,
} from './handoffsModel';
import { NewHandoffDialog } from './NewHandoffDialog';
import { StartHandoffDialog } from './StartHandoffDialog';
import { useHandoffs } from './useHandoffs';
import './handoffs.css';

type Guard = { kind: 'cancel' | 'delete'; handoff: Handoff };

function sectionTitle(section: HandoffSection): string {
  return copy.section[section];
}

export function HandoffsScreen() {
  const { id } = useParams();
  const navigate = useNavigate();
  const toast = useToast();
  const { scope } = useScope();
  const now = useNow(30_000);
  const store = useHandoffs();
  const { handoffs, readOnly, actions, query, data, sendingToAssistant } = store;
  const [showsClosed, setShowsClosed] = useState(false);
  const [creating, setCreating] = useState(false);
  const [editing, setEditing] = useState<string | null>(null);
  const [guard, setGuard] = useState<Guard | null>(null);
  const [assistantDraft, setAssistantDraft] = useState<AssistantDraft | null>(null);
  const [starting, setStarting] = useState<Handoff | null>(null);
  const replyRef = useRef<HTMLTextAreaElement>(null);
  const [focusReply, setFocusReply] = useState(false);

  const listed = id ? handoffs.find((h) => h.id === id) : undefined;
  const single = useQuery({
    queryKey: ['handoff', id],
    queryFn: () => getHandoff(hub, id!),
    enabled: Boolean(id) && query.isSuccess && !listed && !data?.handoffs.some((h) => h.id === id),
    retry: false,
  });
  const selected = listed ?? (single.data?.handoff.id === id ? single.data?.handoff : undefined);

  useEffect(() => {
    if (single.error && isHubError(single.error, 'not_found')) {
      toast.show({ text: errorMessage(single.error) });
      void navigate(paths.handoffs(), { replace: true });
    }
  }, [single.error, toast, navigate]);

  useEffect(() => {
    if (editing && editing !== id) setEditing(null);
  }, [id, editing]);

  useEffect(() => {
    if (focusReply && selected && takesReply(selected)) {
      replyRef.current?.closest('details')?.setAttribute('open', '');
      replyRef.current?.focus();
      setFocusReply(false);
    }
  }, [focusReply, selected]);

  const showsSpace = useMemo(() => new Set(handoffs.map((h) => h.space)).size > 1, [handoffs]);
  const sections = useMemo(
    () =>
      (['forYou', 'open', 'closed'] as HandoffSection[]).map((section) => ({
        section,
        groups: groupedIn(handoffs, section),
      })),
    [handoffs],
  );

  const ask = (kind: Guard['kind'], handoff: Handoff) => {
    if (runMayStart(handoff)) {
      setGuard({ kind, handoff });
      return;
    }
    if (kind === 'cancel') actions.cancel(handoff);
    else remove(handoff);
  };

  const remove = (handoff: Handoff) => {
    actions.delete(handoff);
    if (handoff.id === id) void navigate(paths.handoffs());
  };

  const reply = (handoff: Handoff) => {
    if (handoff.id !== id) void navigate(paths.handoff(handoff.id));
    setFocusReply(true);
  };

  const target = (): Handoff | undefined => {
    const focused = focusedRowId('handoff');
    return (focused ? handoffs.find((h) => h.id === focused) : undefined) ?? selected;
  };

  useScreenKeys(({ key, mod, shift }) => {
    if (mod && !shift && key === 'z') return actions.undoLast();
    if (readOnly || editing) return false;
    if (!mod && key === 'n') {
      setCreating(true);
      return true;
    }
    const handoff = target();
    if (!handoff) return false;
    const kase = caseOf(handoff);
    if (!mod && key === 'e') {
      if (kase === 'closed') actions.restore(handoff);
      else if (kase !== 'runPending') actions.done(handoff);
      return true;
    }
    if (!mod && key === 'r' && takesReply(handoff)) {
      reply(handoff);
      return true;
    }
    if ((mod && key === 'Backspace') || (!mod && key === 'Delete')) {
      ask('delete', handoff);
      return true;
    }
    return false;
  });

  useNewParam(Boolean(data) && !readOnly, () => setCreating(true));
  const narrow = useNarrow();

  const notes = data?.sources.notes;
  const freshness = notes ? { source: 'notes' as const, value: notes } : null;
  const stale = freshness ? bannerText(freshness, now) : null;
  const failure =
    query.error && isHubError(query.error) && query.error.code !== 'offline' && data
      ? notesErrorMessage(query.error, query.dataUpdatedAt)
      : null;

  const rows = (groups: HandoffGroup[]) => {
    const labelled = groups.length > 1;
    return groups.map((group) => (
      <li key={group.name ?? ''} className="handoffs-group">
        {labelled ? (
          <p className={`handoffs-group__title${group.name ? ' t-mono' : ''}`}>{group.name ?? copy.group.general}</p>
        ) : null}
        <ul className="list-section__rows">
          {group.handoffs.map((handoff) => {
            const status = itemStatus(handoff);
            const context: ContextPart[] = contextParts(handoff, now, !(labelled && group.name)).map((part) => {
              const tone = part.status ? statusTone(part.status) : 'quiet';
              return { text: part.text, mono: part.mono, ...(tone !== 'quiet' ? { tone } : {}) };
            });
            const at = noteDate(latestStamp(handoff));
            return (
              <ItemRow
                key={handoff.id}
                to={paths.handoff(handoff.id)}
                title={handoff.title}
                status={status}
                context={context}
                trailing={at ? compactAge(at, now) : null}
                space={showsSpace && scope === 'all' ? handoff.space : null}
                selected={handoff.id === id}
              />
            );
          })}
        </ul>
      </li>
    ));
  };

  let body;
  if (!data) {
    body =
      query.error && isHubError(query.error) ? (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {query.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(query.error)}
        </EmptyState>
      ) : (
        <div aria-busy="true">
          {[
            [copy.section.forYou, 2],
            [copy.section.open, 3],
          ].map(([title, count]) => (
            <ListSection key={String(title)} title={String(title)}>
              {Array.from({ length: Number(count) }, (_, index) => (
                <SkeletonRow key={index} seed={index} />
              ))}
            </ListSection>
          ))}
        </div>
      );
  } else {
    const open = sections.filter((s) => s.section !== 'closed' && s.groups.length > 0);
    const closed = sections.find((s) => s.section === 'closed')!;
    const closedCount = closed.groups.reduce((n, g) => n + g.handoffs.length, 0);
    body = (
      <>
        {open.length === 0 ? (
          <EmptyState action={readOnly ? undefined : { label: copy.new, onClick: () => setCreating(true) }}>{copy.empty}</EmptyState>
        ) : null}
        {open.map(({ section, groups }) => {
          const count = groups.reduce((n, g) => n + g.handoffs.length, 0);
          return (
            <section key={section} className="handoffs-section" aria-labelledby={`handoffs-${section}`}>
              <SectionHeader id={`handoffs-${section}`} title={sectionTitle(section)} count={count} countLabel={copy.count(count)} />
              <ul>{rows(groups)}</ul>
            </section>
          );
        })}
        {closedCount > 0 ? (
          <section className="handoffs-section" aria-labelledby="handoffs-closed">
            <SectionHeader
              id="handoffs-closed"
              title={copy.section.closed}
              count={closedCount}
              countLabel={copy.count(closedCount)}
              expanded={showsClosed}
              controls="handoffs-closed-rows"
              onToggle={() => setShowsClosed((value) => !value)}
            />
            {showsClosed ? <ul id="handoffs-closed-rows">{rows(closed.groups)}</ul> : null}
          </section>
        ) : null}
        {freshness ? (
          <footer className="handoffs-footer">
            <FreshnessChip freshness={freshness} now={now} />
          </footer>
        ) : null}
      </>
    );
  }

  const list = (
    <div className="handoffs" data-list>
      <header className="handoffs__header">
        <h1 className="visually-hidden">{copy.title}</h1>
        {/* On a wide screen the toolbar's "New" creates it, N too. */}
        {narrow ? <CreateButton label={copy.new} disabled={readOnly || !data} onClick={() => setCreating(true)} /> : null}
      </header>
      {failure || stale ? (
        <div className="handoffs__banners">
          <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
            {failure ?? stale}
          </Banner>
        </div>
      ) : null}
      {body}
    </div>
  );

  const detail = selected ? (
    editing === selected.id ? (
      <HandoffEditor key={selected.id} handoff={selected} onClose={() => setEditing(null)} />
    ) : (
      <HandoffDetail
        key={selected.id}
        handoff={selected}
        now={now}
        readOnly={readOnly}
        sendingToAssistant={sendingToAssistant.has(selected.id)}
        replyRef={replyRef}
        actions={{
          done: () => actions.done(selected),
          cancel: () => ask('cancel', selected),
          restore: () => actions.restore(selected),
          delete: () => ask('delete', selected),
          edit: () => setEditing(selected.id),
          sendToAssistant: () => actions.sendToAssistant(selected),
          messageAssistant: () => setAssistantDraft(handoffMessage(selected)),
          copyCommand: actions.copyCommand,
          startSession: () => setStarting(selected),
        }}
      />
    )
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
      <ListDetail list={list} detail={detail} hasSelection={Boolean(id)} backTo={paths.handoffs()} backLabel={copy.title} />
      {creating ? (
        <NewHandoffDialog
          space={scope === 'perso' ? 'perso' : 'pro'}
          repos={data?.repos ?? []}
          onClose={() => setCreating(false)}
          onCreated={(handoff) => {
            setCreating(false);
            void navigate(paths.handoff(handoff.id));
          }}
        />
      ) : null}
      {starting ? (
        <StartHandoffDialog
          handoff={starting}
          onClose={() => setStarting(null)}
          onStarted={(sessionId) => {
            setStarting(null);
            void navigate(paths.session(sessionId));
          }}
        />
      ) : null}
      {assistantDraft ? <SendToAssistantDialog kind="handoff" draft={assistantDraft} onClose={() => setAssistantDraft(null)} /> : null}
      {guard ? (
        <ConfirmDialog
          title={guard.kind === 'delete' ? copy.guard.deleteTitle : copy.guard.cancelTitle}
          message={
            guard.kind === 'delete'
              ? copy.guard.deleteMessage(machineName(machineOf(guard.handoff)))
              : copy.guard.cancelMessage(machineName(machineOf(guard.handoff)))
          }
          confirm={guard.kind === 'delete' ? copy.guard.deleteAction : copy.guard.cancelAction}
          cancel={guard.kind === 'delete' ? copy.guard.deleteKeep : copy.guard.cancelKeep}
          onCancel={() => setGuard(null)}
          onConfirm={() => {
            const { kind, handoff } = guard;
            setGuard(null);
            if (kind === 'cancel') actions.cancel(handoff);
            else remove(handoff);
          }}
        />
      ) : null}
    </>
  );
}
