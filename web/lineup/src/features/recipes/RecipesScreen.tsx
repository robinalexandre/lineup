/**
 * Recettes and Guides (DESIGN §7.7): one list per kind, the selected guide beside it.
 * `/recipes` and `/guides` are the lists, `/guide/<id>` (`hub://guide/<id>`) the same screen
 * with that guide open; a programme opens as Sport's. `?cook=1` puts the cooking stepper over
 * the window, so the browser's back button closes it.
 */

import { useScreenContext } from '../../shared/screenContext';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useMemo, useState } from 'react';
import { useLocation, useNavigate, useParams, useSearchParams } from 'react-router';
import { isHubError } from '../../api/errors';
import { deleteGuide, guideQuery, guidesQuery, isWorkout, type GuideKind, type GuideSummary, type StepsGuide } from '../../api/guides';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { ConfirmDialog } from '../../design/Dialog';
import { Banner, EmptyState, ItemRow, ListDetail, ListSection, SkeletonRow, type ContextPart } from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { elapsed } from '../../shared/format';
import { useNow, useOnline } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { cookingStore } from '../../shared/persoState';
import { isRunning, remainingMs, useTimers, type KitchenTimer } from '../../shared/timers';
import { useToast } from '../../shared/toast';
import { PlaceIntro } from '../../shell/PlaceIntro';
import { ProgrammeView } from '../sport/ProgrammeView';
import { AddMealDialog } from './AddMealDialog';
import { AskAssistantDialog } from './AskAssistantDialog';
import { CookingStepper } from './CookingStepper';
import { recipesCopy as copy } from './copy';
import { deletions, useDeletions } from './deletions';
import { isFinished, assistantRequestStore, useAssistantRequestPolling } from './assistantRequest';
import { baseServings } from './model';
import { RecipeEditorDialog } from './RecipeEditorDialog';
import { RecipeOverview } from './RecipeOverview';
import './recipes.css';
import { offers } from '../../shared/assistant';

type StepsKind = Exclude<GuideKind, 'workout'>;

type Prompt =
  | { kind: 'meal'; guide: StepsGuide }
  | { kind: 'edit'; guide: StepsGuide }
  | { kind: 'ask'; guide: StepsGuide | null }
  | { kind: 'delete'; id: string; title: string; guideKind: StepsKind; rev?: string };

const listPath = (kind: StepsKind) => (kind === 'guide' ? paths.guides() : paths.recipes());

export function RecipesScreen() {
  const { id } = useParams();
  const location = useLocation();
  const navigate = useNavigate();
  const [search, setSearch] = useSearchParams();
  const queryClient = useQueryClient();
  const toast = useToast();
  const online = useOnline();
  const list = useQuery(guidesQuery(hub));
  const detail = useQuery({ ...guideQuery(hub, id ?? ''), enabled: Boolean(id) });
  useScreenContext(id ? { item: { type: 'recipe', id, title: detail.data?.guide.title } } : null);
  const hidden = useDeletions();
  const [prompt, setPrompt] = useState<Prompt | null>(null);
  const [servings, setServings] = useState<{ id: string; value: number } | null>(null);
  const assistantRequest = useAssistantRequestPolling();

  const summaries = useMemo(
    () => (list.data?.data.guides ?? []).filter((guide) => !hidden.has(guide.id)),
    [list.data, hidden],
  );
  const opened = id && detail.data?.guide.id === id ? detail.data.guide : undefined;
  const summary = id ? list.data?.data.guides.find((guide) => guide.id === id) : undefined;
  const kind: StepsKind =
    location.pathname === '/guides' || location.pathname.endsWith('/guides')
      ? 'guide'
      : opened && !isWorkout(opened)
        ? opened.kind
        : summary?.kind === 'guide'
          ? 'guide'
          : 'recipe';
  const readOnly = !online || Boolean(list.data?.offline);
  const shown = summaries.filter((guide) => guide.kind === kind);
  const steps = opened && !isWorkout(opened) ? opened : undefined;
  const title = copy.listTitle(kind);

  // `/guide/<id>` carries no kind: once the guide is known, the sidebar learns its place.
  const place = opened ? (isWorkout(opened) ? 'sport' : opened.kind === 'guide' ? 'guides' : 'recipes') : null;
  useEffect(() => {
    const state = (location.state ?? {}) as Record<string, unknown>;
    if (id && place && state.place !== place) {
      void navigate(`${location.pathname}${location.search}`, { replace: true, state: { ...state, place } });
    }
  }, [id, place, location.state, location.pathname, location.search, navigate]);

  const target = (): { id: string; title: string; kind: StepsKind } | null => {
    const focused = focusedRowId('guide');
    const row = focused ? shown.find((guide) => guide.id === focused) : undefined;
    if (row && row.kind !== 'workout') return { id: row.id, title: row.title, kind: row.kind };
    if (steps) return { id: steps.id, title: steps.title, kind: steps.kind };
    return null;
  };

  const askDelete = (guide: { id: string; title: string; kind: StepsKind; rev?: string }) =>
    setPrompt({ kind: 'delete', id: guide.id, title: guide.title, guideKind: guide.kind, rev: guide.rev });

  /** After the confirmation: the guide goes at once behind "Annuler"; the delete is sent once the toast is gone. */
  const remove = (guide: { id: string; title: string; guideKind: StepsKind; rev?: string }) => {
    const send = async () => {
      try {
        await deleteGuide(hub, guide.id, guide.rev);
        queryClient.setQueryData<typeof list.data>(['guides'], (old) =>
          old ? { ...old, data: { guides: old.data.guides.filter((other) => other.id !== guide.id) } } : old,
        );
        queryClient.removeQueries({ queryKey: ['guide', guide.id] });
        void queryClient.invalidateQueries({ queryKey: ['overview'] });
      } catch (error) {
        if (!isHubError(error)) throw error;
        if (error.code === 'not_found') return;
        toast.show({
          text: `${commonCopy.state.sendFailed} · ${errorMessage(error)}`,
          action: { label: commonCopy.retry, onClick: () => void send() },
        });
      } finally {
        deletions.settle(guide.id);
      }
    };
    deletions.stage(guide.id, () => void send());
    toast.show({ text: copy.toast.deleted(guide.guideKind), action: { label: copy.toast.undo, onClick: () => deletions.undo(guide.id) } });
    if (id === guide.id) void navigate(listPath(guide.guideKind));
  };

  useScreenKeys(({ key, mod, shift }) => {
    if (mod && !shift && key === 'z') return deletions.undoLast();
    if (readOnly) return false;
    if (!mod && key === 'n') {
      setPrompt({ kind: 'ask', guide: steps?.kind === 'recipe' ? steps : null });
      return true;
    }
    if ((mod && key === 'Backspace') || (!mod && key === 'Delete')) {
      const guide = target();
      if (!guide) return false;
      askDelete({ ...guide, rev: steps?.id === guide.id ? steps.rev : undefined });
      return true;
    }
    if (!mod && key === 'e' && steps) {
      setPrompt({ kind: 'edit', guide: steps });
      return true;
    }
    return false;
  });

  const cooking = search.get('cook') !== null && steps !== undefined;
  const openStepper = (step: number | null) => {
    const next = new URLSearchParams(search);
    next.set('cook', '1');
    if (step !== null) next.set('step', String(step));
    else next.delete('step');
    setSearch(next, { state: { cooking: true } });
  };
  const closeStepper = () => {
    if ((location.state as { cooking?: boolean } | null)?.cooking) void navigate(-1);
    else {
      const next = new URLSearchParams(search);
      next.delete('cook');
      next.delete('step');
      setSearch(next, { replace: true });
    }
  };

  // A programme is Sport's own screen.
  if (opened && isWorkout(opened)) {
    return <ProgrammeView guide={opened} logs={detail.data?.logs ?? []} />;
  }

  const factor = (guide: StepsGuide) => {
    const base = baseServings(guide.servings);
    return base && servings?.id === guide.id ? servings.value / base.count : 1;
  };

  const listPane = (
    <div className="recipes" data-list>
      <header className="recipes__header">
        <h1 className="t-title2 screen-title">{title}</h1>
        {offers('requests') ? (
          <button
            type="button"
            className="button button--icon"
            aria-label={copy.action.askAssistant}
            title={`${copy.action.askAssistant} (N)`}
            disabled={readOnly}
            onClick={() => setPrompt({ kind: 'ask', guide: null })}
          >
            <Icon name="sparkles" size={18} />
          </button>
        ) : null}
      </header>
      <div className="recipes__banners">
        {kind === 'guide' ? <p className="t-subheadline t-secondary recipes__intro">{copy.guideIntro}</p> : null}
        {assistantRequest && (assistantRequest.asked ?? 'recipe') === kind ? <AssistantBanner summaries={list.data?.data.guides ?? []} /> : null}
        {list.data?.offline ? (
          <Banner icon="offline">{commonCopy.banner.offlineShort}</Banner>
        ) : list.error && isHubError(list.error) && list.data ? (
          <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void list.refetch() }}>
            {errorMessage(list.error)}
          </Banner>
        ) : null}
      </div>
      <GuideRows
        kind={kind}
        guides={shown}
        selected={id}
        query={list}
        onAsk={offers('requests') && !readOnly ? () => setPrompt({ kind: 'ask', guide: null }) : undefined}
      />
    </div>
  );

  let detailPane;
  if (steps) {
    detailPane = (
      <RecipeOverview
        guide={steps}
        servings={servings?.id === steps.id ? servings.value : null}
        onServings={(value) => setServings(value === null ? null : { id: steps.id, value })}
        readOnly={readOnly}
        actions={{
          start: (step) => openStepper(step),
          addMeal: () => setPrompt({ kind: 'meal', guide: steps }),
          edit: () => setPrompt({ kind: 'edit', guide: steps }),
          askAssistant: () => setPrompt({ kind: 'ask', guide: steps }),
          delete: () => askDelete(steps),
        }}
      />
    );
  } else if (id && detail.error && isHubError(detail.error)) {
    detailPane = (
      <EmptyState
        action={detail.error.code === 'not_found' ? undefined : { label: commonCopy.retry, onClick: () => void detail.refetch() }}
      >
        {detail.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(detail.error)}
      </EmptyState>
    );
  } else if (id) {
    detailPane = (
      <div aria-busy="true">
        <ListSection>
          {Array.from({ length: 4 }, (_, index) => (
            <SkeletonRow key={index} seed={index + 2} />
          ))}
        </ListSection>
      </div>
    );
  } else {
    detailPane = <PlaceIntro />;
  }

  return (
    <>
      <ListDetail list={listPane} detail={detailPane} hasSelection={Boolean(id)} backTo={listPath(kind)} backLabel={title} />
      {cooking && steps ? (
        <CookingStepper
          key={steps.id}
          guide={steps}
          startStep={search.get('step') !== null ? Number(search.get('step')) : null}
          factor={factor(steps)}
          onClose={closeStepper}
        />
      ) : null}
      {prompt?.kind === 'meal' ? <AddMealDialog guide={prompt.guide} onClose={() => setPrompt(null)} /> : null}
      {prompt?.kind === 'edit' ? <RecipeEditorDialog guide={prompt.guide} onClose={() => setPrompt(null)} /> : null}
      {prompt?.kind === 'ask' ? <AskAssistantDialog guide={prompt.guide} kind={kind} onClose={() => setPrompt(null)} /> : null}
      {prompt?.kind === 'delete' ? (
        <ConfirmDialog
          title={copy.delete.title(prompt.guideKind)}
          message={copy.delete.message(prompt.guideKind)}
          confirm={copy.action.deleteConfirm}
          cancel={commonCopy.cancel}
          onCancel={() => setPrompt(null)}
          onConfirm={() => {
            setPrompt(null);
            remove(prompt);
          }}
        />
      ) : null}
    </>
  );
}

function GuideRows({
  kind,
  guides,
  selected,
  query,
  onAsk,
}: {
  kind: StepsKind;
  guides: GuideSummary[];
  selected: string | undefined;
  query: { data?: unknown; error: unknown; refetch: () => unknown };
  onAsk: (() => void) | undefined;
}) {
  const cooking = cookingStore.use();
  const running = useTimers().filter(isRunning);
  const ticking = running.length > 0;

  if (!query.data) {
    if (query.error && isHubError(query.error)) {
      return (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {query.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(query.error)}
        </EmptyState>
      );
    }
    return (
      <div aria-busy="true">
        <ListSection>
          {Array.from({ length: 4 }, (_, index) => (
            <SkeletonRow key={index} seed={index} />
          ))}
        </ListSection>
      </div>
    );
  }
  if (guides.length === 0) {
    return (
      <EmptyState action={onAsk ? { label: copy.action.askAssistant, onClick: onAsk } : undefined}>{copy.empty}</EmptyState>
    );
  }
  return (
    <ListSection>
      {guides.map((guide) => {
        const context: ContextPart[] = [];
        const saved = cooking[guide.id];
        if (saved) context.push({ text: copy.inProgress(saved.index + 1), tone: 'pending' });
        if (guide.steps !== undefined) context.push({ text: copy.steps(guide.steps) });
        if (guide.duration_minutes) context.push({ text: copy.duration(guide.duration_minutes) });
        const soonest = running.filter((timer) => timer.guideId === guide.id);
        return (
          <ItemRow
            key={guide.id}
            to={paths.guide(guide.id)}
            title={guide.title}
            symbol={{
              icon: kind === 'guide' ? 'guides' : 'recipes',
              color: kind === 'guide' ? 'var(--domain-guides)' : 'var(--domain-recipes)',
            }}
            context={context}
            trailing={ticking && soonest.length > 0 ? <Countdown timers={soonest} /> : null}
            selected={guide.id === selected}
          />
        );
      })}
    </ListSection>
  );
}

function Countdown({ timers }: { timers: KitchenTimer[] }) {
  const now = useNow(1000);
  const left = Math.min(...timers.map((timer) => remainingMs(timer, now.getTime())));
  return <time className="recipes__countdown">{elapsed(left + 999)}</time>;
}

/** The latest request to the assistant above the recipes: under way, then what came of it. */
function AssistantBanner({ summaries }: { summaries: GuideSummary[] }) {
  const request = assistantRequestStore.use();
  const navigate = useNavigate();
  if (!request) return null;
  const found = summaries.filter((guide) => request.guides.includes(guide.id));
  const finished = isFinished(request);
  const text =
    request.status === 'done'
      ? found.length > 0
        ? request.asked === 'guide'
          ? copy.assistant.doneGuide
          : copy.assistant.done(found.length)
        : copy.assistant.doneNone
      : request.status === 'failed'
        ? copy.assistant.failed
        : request.asked === 'guide'
          ? copy.assistant.runningGuide
          : copy.assistant.running;
  return (
    <div className={`banner assistant-banner${request.status === 'failed' ? ' banner--red' : ''}`} role="status">
      {finished ? <Icon name={request.status === 'done' ? 'sparkles' : 'warning'} size={16} /> : <span className="assistant-banner__spinner" aria-hidden="true" />}
      <span className="banner__text">{text}</span>
      {found[0] ? (
        <button type="button" className="button button--plain" onClick={() => void navigate(paths.guide(found[0]!.id))}>
          {copy.action.see}
        </button>
      ) : null}
      {finished ? (
        <button type="button" className="button button--icon" aria-label={copy.assistant.dismiss} title={copy.assistant.dismiss} onClick={() => assistantRequestStore.clear()}>
          <Icon name="close" size={14} />
        </button>
      ) : null}
    </div>
  );
}
