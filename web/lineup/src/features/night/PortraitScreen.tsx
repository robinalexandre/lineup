/**
 * Portrait (docs/hub-api.md §21): what the assistant knows of the user today, stable things to
 * correct or forget. A new portrait to read first when a night wrote one (kept, dropped or
 * reworded line by line, then adopted or refused), the portrait adopted, what is kept about the
 * user, and the habits guessed then checked. What a night learned and still waits for an answer
 * is answered on Rêves, one link away, shown right under the portrait to read; the writes made
 * without asking live on Autorisations. The lists that grow (what is kept, the guesses checked)
 * show their five newest, then "Tout voir" opens the whole list on a screen of its own, with
 * the same actions. Every change is a tap of the user's; the hub applies its own guards.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Fragment, useEffect, useState, type ReactElement, type ReactNode } from 'react';
import { Link } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  adoptPortrait,
  dropWaitingPortrait,
  forgetAdoptedPortrait,
  forgetFact,
  forgetPortraitLine,
  portraitQuery,
  rewordFact,
  rewordPortraitLine,
  type Guesses,
  type MemoryFact,
  type Portrait,
  type PortraitLine,
  type PortraitSection,
  type WaitingPortrait,
} from '../../api/portrait';
import { paths } from '../../app/links';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { offers } from '../../shared/assistant';
import { commonCopy } from '../../shared/copy';
import { dayTitle, longDay, onDay } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { AssistantProblem, FormSection } from '../settings/AssistantParts';
import { language } from '../../shared/i18n';
import { nightCopy, portraitCopy as copy } from './copy';
import { NightPage, RewordDialog, nightErrorText } from './parts';

const LINE_MAX = 300;
/** How many rows of a list that grows Portrait shows before "Tout voir". */
const PREVIEW = 5;
/** A full list longer than this gets a search field. */
const SEARCH_FROM = 20;

/** The whole Portrait, or one of its long lists on a screen of its own. */
export type PortraitScope = 'all' | 'facts' | 'guesses';

/** The facts written most recently first: by day, then the later in the memory first. */
export function recentFirst(facts: MemoryFact[]): MemoryFact[] {
  return facts
    .map((fact, index) => ({ fact, index }))
    .sort((a, b) => (b.fact.since ?? '').localeCompare(a.fact.since ?? '') || b.index - a.index)
    .map(({ fact }) => fact);
}

type Ask =
  | { kind: 'refuse' }
  | { kind: 'forgetAll' }
  | { kind: 'forgetLine'; line: PortraitLine }
  | { kind: 'forgetFact'; fact: MemoryFact }
  | { kind: 'rewordWaiting'; line: PortraitLine }
  | { kind: 'rewordLine'; line: PortraitLine }
  | { kind: 'rewordFact'; fact: MemoryFact };

/** "Écrit cette nuit, …", "Écrit hier, …": a night's work is done by the next morning. */
function written(night: string, today: Date): string {
  const [y, m, d] = night.split('-').map(Number);
  const morning = new Date(y!, m! - 1, d! + 1);
  const isLastNight = morning.getTime() >= new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime();
  const key = `${morning.getFullYear()}-${String(morning.getMonth() + 1).padStart(2, '0')}-${String(morning.getDate()).padStart(2, '0')}`;
  return copy.written(isLastNight ? copy.lastNight : onDay(key, today));
}

export function PortraitScreen({ scope = 'all' }: { scope?: PortraitScope }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const query = useQuery(portraitQuery(hub));
  const [dropped, setDropped] = useState<Set<string>>(new Set());
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [ask, setAsk] = useState<Ask | null>(null);
  const [search, setSearch] = useState('');
  const data = query.data;
  const waiting = data?.portrait?.waiting ?? null;
  const waitingRev = waiting?.rev;
  const today = new Date();

  // A new waiting portrait starts with every line kept as the night wrote it.
  useEffect(() => {
    setDropped(new Set());
    setEdits({});
  }, [waitingRev]);

  const failed = (error: unknown) => {
    toast.show({ text: nightErrorText(error, copy.off) });
    if (isHubError(error) && (error.code === 'changed_elsewhere' || error.code === 'not_found')) void query.refetch();
  };

  const write = async (call: () => Promise<Portrait>, done: string): Promise<boolean> => {
    try {
      queryClient.setQueryData(portraitQuery(hub).queryKey, await call());
      toast.show({ text: done });
      return true;
    } catch (error) {
      failed(error);
      return false;
    }
  };

  const toggle = (id: string) =>
    setDropped((current) => {
      const next = new Set(current);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const confirm = () => {
    const current = ask;
    setAsk(null);
    if (!current) return;
    switch (current.kind) {
      case 'refuse':
        if (waiting) void write(() => dropWaitingPortrait(hub, waiting.rev), copy.refused);
        return;
      case 'forgetAll':
        void write(() => forgetAdoptedPortrait(hub), copy.forgotten);
        return;
      case 'forgetLine':
        void write(() => forgetPortraitLine(hub, current.line.id), copy.lineForgotten);
        return;
      case 'forgetFact':
        void write(() => forgetFact(hub, current.fact.id), copy.factForgotten);
        return;
      default:
        return;
    }
  };

  const factRow = (fact: MemoryFact) => (
    <LineRow key={fact.id} id={fact.id} text={fact.text} note={factNote(fact, today)}>
      <button type="button" className="button button--plain" onClick={() => setAsk({ kind: 'rewordFact', fact })}>
        {nightCopy.reword}
      </button>
      <button type="button" className="button button--plain assistant-row__destructive" onClick={() => setAsk({ kind: 'forgetFact', fact })}>
        {nightCopy.forget}
      </button>
    </LineRow>
  );

  const memoryStatus = (memory: { facts: MemoryFact[]; unavailable: boolean }) => (
    <>
      {memory.unavailable ? <p className="assistant-row assistant-row__pending">{copy.memoryUnavailable}</p> : null}
      {!memory.unavailable && memory.facts.length === 0 ? <p className="assistant-row t-secondary">{copy.memoryEmpty}</p> : null}
    </>
  );

  const page =
    scope === 'facts'
      ? { title: copy.memory, intro: copy.memoryFooter }
      : scope === 'guesses'
        ? { title: copy.recent, intro: copy.habitsFooter }
        : { title: copy.title, intro: copy.intro };

  const facts = data?.memory ? recentFirst(data.memory.facts) : [];
  const lang = language();
  const words = search.trim().toLocaleLowerCase(lang);
  const found = words ? facts.filter((fact) => fact.text.toLocaleLowerCase(lang).includes(words)) : facts;

  return (
    <NightPage title={page.title} intro={page.intro} saidAbove={page.intro === copy.intro} back={scope === 'all' ? undefined : { to: paths.portrait(), label: copy.title }}>
      {query.error ? <AssistantProblem text={nightErrorText(query.error, copy.off)} onRetry={() => void query.refetch()} /> : null}
      {!query.error && query.isPending ? <p className="t-secondary">{nightCopy.loading}</p> : null}
      {data && scope === 'facts' && data.memory ? (
        <>
          {facts.length > SEARCH_FROM ? (
            <input
              type="search"
              className="form-input"
              value={search}
              placeholder={copy.searchFacts}
              aria-label={copy.searchFacts}
              onChange={(event) => setSearch(event.target.value)}
              autoComplete="off"
            />
          ) : null}
          <FormSection>
            {memoryStatus(data.memory)}
            {found.map(factRow)}
            {words && found.length === 0 ? <p className="assistant-row t-secondary">{copy.noMatch}</p> : null}
          </FormSection>
        </>
      ) : null}
      {data && scope === 'guesses' && data.guesses ? (
        <FormSection>
          {data.guesses.recent.map((guess, index) => (
            <RecentGuessRow key={`recent-${index}`} guess={guess} index={index} today={today} />
          ))}
        </FormSection>
      ) : null}
      {data && scope === 'all' ? (
        <>
          {waiting ? (
            <WaitingSection
              waiting={waiting}
              today={today}
              dropped={dropped}
              edits={edits}
              onToggle={toggle}
              onReword={(line) => setAsk({ kind: 'rewordWaiting', line })}
              onRefuse={() => setAsk({ kind: 'refuse' })}
              onAdopt={() => {
                const total = waiting.sections.reduce((n, section) => n + section.items.length, 0);
                if (dropped.size >= total) {
                  toast.show({ text: copy.allDropped });
                  return;
                }
                void write(() => adoptPortrait(hub, waiting.rev, [...dropped], edits), copy.adopted);
              }}
            />
          ) : null}
          {data.memory && data.to_keep.length > 0 && offers('dreams') ? (
            <FormSection>
              <Link className="assistant-row night__link" to={paths.dreams()}>
                <Icon name="moon" size={15} />
                <span>{copy.toKeepLink(data.to_keep.length)}</span>
              </Link>
            </FormSection>
          ) : null}
          {data.portrait ? (
            <FormSection title={copy.mine} footer={data.portrait.adopted ? copy.mineFooter : undefined}>
              {data.portrait.adopted ? (
                <>
                  {data.portrait.adopted.since ? (
                    <p className="night__subhead night__subhead--plain">{copy.since(onDay(data.portrait.adopted.since, today))}</p>
                  ) : null}
                  <Lines
                    sections={data.portrait.adopted.sections}
                    render={(line) => (
                      <LineRow key={line.id} id={line.id} text={line.text}>
                        <button type="button" className="button button--plain" onClick={() => setAsk({ kind: 'rewordLine', line })}>
                          {nightCopy.reword}
                        </button>
                        <button
                          type="button"
                          className="button button--plain assistant-row__destructive"
                          onClick={() => setAsk({ kind: 'forgetLine', line })}
                        >
                          {nightCopy.forget}
                        </button>
                      </LineRow>
                    )}
                  />
                  <div className="night__bar">
                    <button type="button" className="button button--plain assistant-row__destructive" onClick={() => setAsk({ kind: 'forgetAll' })}>
                      {copy.forgetAll}
                    </button>
                  </div>
                </>
              ) : (
                <p className="assistant-row t-secondary">{copy.noPortrait}</p>
              )}
            </FormSection>
          ) : null}
          {data.memory ? (
            <FormSection title={copy.memory} footer={copy.memoryFooter}>
              {memoryStatus(data.memory)}
              {facts.slice(0, PREVIEW).map(factRow)}
              {facts.length > PREVIEW ? <SeeAll to={paths.portraitFacts()} count={facts.length} /> : null}
            </FormSection>
          ) : null}
          {data.guesses ? <HabitsSection guesses={data.guesses} today={today} /> : null}
        </>
      ) : null}

      {ask?.kind === 'refuse' ? (
        <ConfirmDialog title={copy.refuseTitle} message={copy.refuseMessage} confirm={copy.refuse} cancel={nightCopy.cancel} onCancel={() => setAsk(null)} onConfirm={confirm} />
      ) : null}
      {ask?.kind === 'forgetAll' ? (
        <ConfirmDialog title={copy.forgetAllTitle} message={copy.forgetAllMessage} confirm={nightCopy.forget} cancel={nightCopy.cancel} onCancel={() => setAsk(null)} onConfirm={confirm} />
      ) : null}
      {ask?.kind === 'forgetLine' ? (
        <ConfirmDialog
          title={copy.forgetLineTitle}
          message={copy.forgetLineMessage(ask.line.text)}
          confirm={nightCopy.forget}
          cancel={nightCopy.cancel}
          onCancel={() => setAsk(null)}
          onConfirm={confirm}
        />
      ) : null}
      {ask?.kind === 'forgetFact' ? (
        <ConfirmDialog title={copy.forgetFactTitle} message={copy.forgetFactMessage} confirm={nightCopy.forget} cancel={nightCopy.cancel} onCancel={() => setAsk(null)} onConfirm={confirm} />
      ) : null}
      {ask?.kind === 'rewordWaiting' ? (
        <RewordDialog
          title={nightCopy.reword}
          initial={edits[ask.line.id] ?? ask.line.text}
          max={LINE_MAX}
          onClose={() => setAsk(null)}
          onSave={async (text) => {
            const id = ask.line.id;
            setEdits((current) => ({ ...current, [id]: text }));
            setDropped((current) => {
              const next = new Set(current);
              next.delete(id);
              return next;
            });
            return true;
          }}
        />
      ) : null}
      {ask?.kind === 'rewordLine' ? (
        <RewordDialog
          title={nightCopy.reword}
          initial={ask.line.text}
          max={LINE_MAX}
          onClose={() => setAsk(null)}
          onSave={(text) => write(() => rewordPortraitLine(hub, ask.line.id, text), copy.lineReworded)}
        />
      ) : null}
      {ask?.kind === 'rewordFact' ? (
        <RewordDialog
          title={nightCopy.reword}
          initial={ask.fact.text}
          max={LINE_MAX}
          onClose={() => setAsk(null)}
          onSave={(text) => write(() => rewordFact(hub, ask.fact.id, text), copy.factReworded)}
        />
      ) : null}
    </NightPage>
  );
}

/** « Retenu le 2 octobre · jusqu’au 30 novembre » */
function factNote(fact: MemoryFact, today: Date): string | undefined {
  const parts = [fact.since ? copy.factSince(onDay(fact.since, today)) : null, fact.until ? copy.factUntil(longDay(fact.until, today)) : null];
  const text = parts.filter(Boolean).join(' · ');
  return text || undefined;
}

function Lines({ sections, render }: { sections: PortraitSection[]; render: (line: PortraitLine) => ReactElement }) {
  return (
    <>
      {sections.map((section, index) => (
        <Fragment key={`${index}-${section.title ?? ''}`}>
          {section.title ? <p className="night__subhead">{section.title}</p> : null}
          {section.items.map(render)}
        </Fragment>
      ))}
    </>
  );
}

function LineRow({
  id,
  text,
  note,
  className = '',
  children,
}: {
  id: string;
  text: string;
  note?: string | undefined;
  className?: string;
  children: ReactNode;
}) {
  return (
    <div className={`assistant-row ${className}`} data-testid={`line-${id}`}>
      <div className="assistant-row__text">
        <p className="t-body">{text}</p>
        {note ? <p className="t-footnote t-secondary">{note}</p> : null}
      </div>
      <div className="assistant-row__actions" role="group" aria-label={text}>
        {children}
      </div>
    </div>
  );
}

function WaitingSection({
  waiting,
  today,
  dropped,
  edits,
  onToggle,
  onReword,
  onRefuse,
  onAdopt,
}: {
  waiting: WaitingPortrait;
  today: Date;
  dropped: Set<string>;
  edits: Record<string, string>;
  onToggle: (id: string) => void;
  onReword: (line: PortraitLine) => void;
  onRefuse: () => void;
  onAdopt: () => void;
}) {
  const total = waiting.sections.reduce((n, section) => n + section.items.length, 0);
  const changed = dropped.size > 0 || Object.keys(edits).length > 0;
  return (
    <FormSection title={copy.waiting} footer={copy.waitingFooter}>
      {waiting.night || waiting.what_moved ? (
        <div className="night__moved">
          {waiting.night ? <p className="t-footnote t-secondary">{written(waiting.night, today)}</p> : null}
          {waiting.what_moved ? (
            <>
              <p className="night-card__label">{copy.whatMoved}</p>
              <p className="t-body">{waiting.what_moved}</p>
            </>
          ) : null}
        </div>
      ) : null}
      <Lines
        sections={waiting.sections}
        render={(line) => {
          const isDropped = dropped.has(line.id);
          const edited = edits[line.id];
          return (
            <LineRow
              key={line.id}
              id={line.id}
              text={edited ?? line.text}
              className={isDropped ? 'night__line--dropped' : edited ? 'night__line--edited' : ''}
            >
              <button type="button" className="button button--plain" onClick={() => onReword(line)} disabled={isDropped}>
                {nightCopy.reword}
              </button>
              <button type="button" className="button button--plain" aria-pressed={isDropped} onClick={() => onToggle(line.id)}>
                {isDropped ? nightCopy.keep : nightCopy.drop}
              </button>
            </LineRow>
          );
        }}
      />
      <div className="night__bar">
        <button type="button" className="button button--plain assistant-row__destructive" onClick={onRefuse}>
          {copy.refuse}
        </button>
        <button type="button" className="button button--primary" onClick={onAdopt}>
          {changed ? copy.adoptCount(total - dropped.size, total) : copy.adopt}
        </button>
      </div>
    </FormSection>
  );
}

function HabitsSection({ guesses, today }: { guesses: Guesses; today: Date }) {
  return (
    <FormSection title={copy.habits} footer={copy.habitsFooter}>
      <div className="night__score">
        <p className="t-title3">{guesses.checked > 0 ? copy.record(guesses.came_true, guesses.checked, guesses.days) : copy.noRecord}</p>
        {guesses.sure_checked > 0 ? <p className="t-footnote t-secondary">{copy.sure(guesses.sure_came_true, guesses.sure_checked)}</p> : null}
        <p className="t-footnote t-secondary">{guesses.told_in_the_briefing ? copy.told : copy.notTold}</p>
      </div>
      <p className="night__subhead">{copy.today}</p>
      {guesses.today.length === 0 ? <p className="assistant-row t-secondary">{copy.todayEmpty}</p> : null}
      {guesses.today.map((guess, index) => (
        <div key={`today-${index}`} className="assistant-row">
          <p className="t-body assistant-row__text">{guess.what}</p>
          <span className="night__state">{copy.likelihood(guess.confidence)}</span>
        </div>
      ))}
      {guesses.recent.length > 0 ? <p className="night__subhead">{copy.recent}</p> : null}
      {guesses.recent.slice(0, PREVIEW).map((guess, index) => (
        <RecentGuessRow key={`recent-${index}`} guess={guess} index={index} today={today} />
      ))}
      {guesses.recent.length > PREVIEW ? <SeeAll to={paths.portraitGuesses()} count={guesses.recent.length} /> : null}
    </FormSection>
  );
}

function RecentGuessRow({ guess, index, today }: { guess: Guesses['recent'][number]; index: number; today: Date }) {
  return (
    <div className="assistant-row" data-testid={`guess-${guess.day}-${index}`}>
      <div className="assistant-row__text">
        <p className="t-body">{guess.what}</p>
        <p className="t-footnote t-secondary">{dayTitle(guess.day, today)}</p>
      </div>
      <span className={`night__state ${guess.came_true === true ? 'night__good' : guess.came_true === false ? 'night__bad' : ''}`}>
        {guess.came_true === true ? copy.cameTrue : guess.came_true === false ? copy.missed : copy.unchecked}
      </span>
    </div>
  );
}

/** "Tout voir (12)": the whole list on a screen of its own. */
function SeeAll({ to, count }: { to: string; count: number }) {
  return (
    <Link className="assistant-row night__link" to={to}>
      {commonCopy.seeAll(count)}
    </Link>
  );
}
