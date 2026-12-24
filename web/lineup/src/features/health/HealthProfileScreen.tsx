/**
 * My profile (docs/health-profile.md): what the user says about themselves and the day's
 * targets. Typed fields are saved together with Save; the switch and the suggestion at once.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent } from 'react';
import { healthProfileQuery, saveHealthProfile, type Band, type HealthProfile, type ProfileChange } from '../../api/healthProfile';
import { hub } from '../../api/hub';
import { isHubError } from '../../api/errors';
import { Banner, EmptyState } from '../../design/components';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { clock, number } from '../../shared/format';
import { useOnline } from '../../shared/hooks';
import { listOf, locale } from '../../shared/i18n';
import { useToast } from '../../shared/toast';
import { mealsCopy } from '../meals/copy';
import { bandText } from '../meals/mealsModel';
import { FormSection, SwitchRow } from '../settings/AssistantParts';
import { healthCopy as copy } from './copy';
import './health.css';

type TextField = 'weight_kg' | 'height_cm' | 'birth_year' | 'sex' | 'activity' | 'goal' | 'goal_words';
type TargetField = 'kcal' | 'protein_g';
type Draft = Partial<Record<TextField | `${TargetField}_low` | `${TargetField}_high`, string>>;
type Problem = { field: string; text: string };

const NUMERIC: TextField[] = ['weight_kg', 'height_cm', 'birth_year'];
const TEXT_FIELDS: TextField[] = [...NUMERIC, 'sex', 'activity', 'goal', 'goal_words'];
const TARGET_FIELDS: TargetField[] = ['kcal', 'protein_g'];

const plain = (value: number | null | undefined) =>
  value === null || value === undefined ? '' : value.toLocaleString(locale(), { useGrouping: false });

const parsed = (text: string) => Number(text.trim().replace(',', '.'));

function held(data: HealthProfile, key: keyof Draft): string {
  const target = /^(kcal|protein_g)_(low|high)$/.exec(key);
  if (target) return plain(data.profile[target[1] as TargetField]?.[target[2] === 'low' ? 0 : 1]);
  const value = data.profile[key as TextField];
  return typeof value === 'number' ? plain(value) : (value ?? '');
}

/** What the draft changes, or the first field that cannot be read. */
function changeOf(data: HealthProfile, draft: Draft): { change: ProfileChange; problem: Problem | null } {
  const change: Record<string, unknown> = {};
  const text = (key: keyof Draft) => (draft[key] ?? held(data, key)).trim();
  const changed = (key: keyof Draft) => draft[key] !== undefined && text(key) !== held(data, key).trim();
  const failed = (field: string, message: string) => ({ change: {}, problem: { field, text: message } });
  for (const field of TEXT_FIELDS) {
    if (!changed(field)) continue;
    const value = text(field);
    if (value === '') change[field] = null;
    else if (!NUMERIC.includes(field)) change[field] = value;
    else if (Number.isFinite(parsed(value))) change[field] = parsed(value);
    else return failed(field, copy.problem.number!);
  }
  for (const field of TARGET_FIELDS) {
    if (!changed(`${field}_low`) && !changed(`${field}_high`)) continue;
    const low = text(`${field}_low`);
    const high = text(`${field}_high`);
    if (low === '' && high === '') change[field] = null;
    else if (low === '' || high === '') return failed(field, copy.problem.both!);
    else if (Number.isFinite(parsed(low)) && Number.isFinite(parsed(high))) change[field] = [parsed(low), parsed(high)];
    else return failed(field, copy.problem.number!);
  }
  return { change: change as ProfileChange, problem: null };
}

const same = (a: Band | null | undefined, b: Band | null) => b === null || (!!a && a[0] === b[0] && a[1] === b[1]);

export function HealthProfileScreen() {
  const titleId = useId();
  const online = useOnline();
  const query = useQuery(healthProfileQuery(hub));
  const data = query.data?.data;
  const readOnly = !online || (query.data?.offline ?? false) || isHubError(query.error, 'offline');

  let body;
  if (data) {
    body = <ProfileForm data={data} readOnly={readOnly} />;
  } else if (query.error && isHubError(query.error)) {
    const { code } = query.error;
    body = (
      <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
        {code === 'offline' ? commonCopy.state.offlineEmpty : code === 'not_found' ? copy.off : errorMessage(query.error)}
      </EmptyState>
    );
  } else {
    body = (
      <p className="t-secondary" aria-busy="true">
        {copy.loading}
      </p>
    );
  }

  return (
    <section className="settings health" aria-labelledby={titleId}>
      <h1 className="t-large-title screen-title" id={titleId}>
        {copy.title}
      </h1>
      {query.data?.offline ? (
        <Banner tone="amber" icon="offline">
          {commonCopy.banner.offline(clock(new Date(query.dataUpdatedAt || Date.now())))}
        </Banner>
      ) : null}
      {body}
    </section>
  );
}

function ProfileForm({ data, readOnly }: { data: HealthProfile; readOnly: boolean }) {
  const ids = useId();
  const toast = useToast();
  const queryClient = useQueryClient();
  const [draft, setDraft] = useState<Draft>({});
  const [problem, setProblem] = useState<Problem | null>(null);
  const [sending, setSending] = useState<'save' | 'suggestion' | 'toggle' | null>(null);
  const saving = sending !== null;

  const value = (key: keyof Draft) => draft[key] ?? held(data, key);
  const set = (key: keyof Draft, text: string) => {
    setDraft((current) => ({ ...current, [key]: text }));
    setProblem(null);
  };
  const { change, problem: unreadable } = changeOf(data, draft);
  const dirty = unreadable !== null || Object.keys(change).length > 0;

  const send = async (source: 'save' | 'suggestion' | 'toggle', sent: ProfileChange, clears: (key: keyof Draft) => boolean) => {
    setSending(source);
    setProblem(null);
    try {
      const answer = await saveHealthProfile(hub, sent);
      queryClient.setQueryData(healthProfileQuery(hub).queryKey, (old) =>
        old ? { ...old, data: answer, offline: false } : old,
      );
      setDraft((current) => Object.fromEntries(Object.entries(current).filter(([key]) => !clears(key as keyof Draft))));
      void queryClient.invalidateQueries({ queryKey: ['meals'] });
      void queryClient.invalidateQueries({ queryKey: ['overview'] });
      toast.show({ text: copy.saved });
    } catch (error) {
      if (!isHubError(error)) throw error;
      if (error.code === 'invalid' && error.field) {
        setProblem({ field: error.field, text: copy.problem[error.field] ?? copy.problem.other! });
      } else toast.show({ text: `${commonCopy.state.sendFailed} · ${errorMessage(error)}` });
    } finally {
      setSending(null);
    }
  };

  const submit = (event: FormEvent) => {
    event.preventDefault();
    if (readOnly || saving || !dirty) return;
    if (unreadable) setProblem(unreadable);
    else void send('save', change, () => true);
  };

  const useSuggestion = () => {
    const { kcal, protein_g } = data.suggested;
    const sent: ProfileChange = { ...(kcal ? { kcal } : {}), ...(protein_g ? { protein_g } : {}) };
    void send('suggestion', sent, (key) => Object.keys(sent).some((name) => key.startsWith(`${name}_`)));
  };

  const problemOf = (field: string) =>
    problem?.field === field ? (
      <p className="form-problem t-footnote health__problem" role="alert">
        {problem.text}
      </p>
    ) : null;

  const numberRow = (field: TextField, label: string, unit?: string) => (
    <>
      <div className="form-row">
        <label htmlFor={`${ids}-${field}`}>{label}</label>
        <span className="form-row__end">
          <input
            id={`${ids}-${field}`}
            className="form-input form-input--number form-input--end"
            inputMode={field === 'birth_year' ? 'numeric' : 'decimal'}
            placeholder={copy.optional}
            autoComplete="off"
            value={value(field)}
            onChange={(event) => set(field, event.target.value)}
          />
          <span className="health__unit t-secondary">{unit}</span>
        </span>
      </div>
      {problemOf(field)}
    </>
  );

  const choiceRow = (field: TextField, label: string, choices: string[], words: Record<string, string>) => (
    <>
      <div className="form-row">
        <label htmlFor={`${ids}-${field}`}>{label}</label>
        <select id={`${ids}-${field}`} className="field__input" value={value(field)} onChange={(event) => set(field, event.target.value)}>
          <option value="">{copy.notSaid}</option>
          {choices.map((choice) => (
            <option key={choice} value={choice}>
              {words[choice] ?? choice}
            </option>
          ))}
        </select>
      </div>
      {problemOf(field)}
    </>
  );

  const targetRow = (field: TargetField, label: string, unit: string) => (
    <>
      <div className="form-row health__target">
        <span>{label}</span>
        <span className="form-row__end">
          <input
            className="form-input form-input--number form-input--end"
            inputMode="numeric"
            aria-label={copy.targets.low(label)}
            placeholder={plain(data.targets[field]?.band[0]) || '—'}
            autoComplete="off"
            value={value(`${field}_low`)}
            onChange={(event) => set(`${field}_low`, event.target.value)}
          />
          <span className="t-secondary">{copy.targets.to}</span>
          <input
            className="form-input form-input--number form-input--end"
            inputMode="numeric"
            aria-label={copy.targets.high(label)}
            placeholder={plain(data.targets[field]?.band[1]) || '—'}
            autoComplete="off"
            value={value(`${field}_high`)}
            onChange={(event) => set(`${field}_high`, event.target.value)}
          />
          <span className="health__unit t-secondary">{unit}</span>
        </span>
      </div>
      {problemOf(field)}
    </>
  );

  const { weight, suggested, targets } = data;
  const fromServer = TARGET_FIELDS.flatMap((field) => {
    const target = targets[field];
    if (target?.source !== 'server') return [];
    const label = field === 'kcal' ? copy.targets.energy : copy.targets.protein;
    return [copy.targets.server(label, bandText(target.band, field === 'kcal' ? 'kcal' : 'g'))];
  });
  const suggestions = [
    suggested.kcal ? { label: copy.targets.energy, text: bandText(suggested.kcal, 'kcal') } : null,
    suggested.protein_g ? { label: copy.targets.protein, text: bandText(suggested.protein_g, 'g') } : null,
  ].filter((item) => item !== null);
  const taken = same(data.profile.kcal, suggested.kcal) && same(data.profile.protein_g, suggested.protein_g);
  const missing = suggested.missing.map((name) => copy.fields[name] ?? name);
  const named = ['weight_kg', 'height_cm', 'birth_year', 'sex', 'activity', 'goal', 'goal_words', 'kcal', 'protein_g'];

  return (
    <form className="health__form" onSubmit={submit} noValidate>
      <fieldset className="health__fields" disabled={readOnly}>
        <FormSection title={copy.about.title} footer={copy.about.footer}>
          {weight.source === 'measured' && weight.value !== null ? (
            <div className="form-row health__measured">
              <span>{copy.about.weight}</span>
              <span className="health__reading">
                <span>{`${number(weight.value, Number.isInteger(weight.value) ? 0 : 1)}\u00a0kg`}</span>
                <span className="t-footnote t-secondary">{copy.about.measured}</span>
              </span>
            </div>
          ) : (
            numberRow('weight_kg', copy.about.weight, 'kg')
          )}
          {numberRow('height_cm', copy.about.height, 'cm')}
          {numberRow('birth_year', copy.about.birthYear)}
          {choiceRow('sex', copy.about.sex, data.choices.sex, copy.sex)}
          {choiceRow('activity', copy.about.activity, data.choices.activity, copy.activity)}
        </FormSection>

        <FormSection title={copy.goal.title}>
          {choiceRow('goal', copy.goal.aim, data.choices.goal, copy.goals)}
          <div className="form-field">
            <label className="t-footnote t-secondary" htmlFor={`${ids}-words`}>
              {copy.goal.words}
            </label>
            <input
              id={`${ids}-words`}
              className="form-input"
              maxLength={200}
              placeholder={copy.goal.wordsHint}
              value={value('goal_words')}
              onChange={(event) => set('goal_words', event.target.value)}
            />
          </div>
          {problemOf('goal_words')}
        </FormSection>

        <FormSection title={copy.targets.title} footer={copy.targets.footer}>
          {targetRow('kcal', copy.targets.energy, mealsCopy.unit.kcalShort)}
          {targetRow('protein_g', copy.targets.protein, mealsCopy.unit.gShort)}
          {fromServer.map((line) => (
            <p key={line} className="health__note t-footnote t-secondary">
              {line}
            </p>
          ))}
        </FormSection>

        {problem && !named.includes(problem.field) ? (
          <p className="form-problem t-footnote health__problem" role="alert">
            {problem.text}
          </p>
        ) : null}
        <PendingButton type="submit" className="button--primary health__save" pending={sending === 'save'} disabled={sending === null ? !dirty : sending !== 'save'}>
          {copy.save}
        </PendingButton>

        <FormSection title={copy.suggestion.title} footer={copy.suggestion.disclaimer}>
          {suggestions.map((item) => (
            <div key={item.label} className="form-row">
              <span>{item.label}</span>
              <span>{item.text}</span>
            </div>
          ))}
          {suggested.held === 'minor' ? <p className="health__note">{copy.suggestion.minor}</p> : null}
          {suggested.held === 'underweight' ? <p className="health__note">{copy.suggestion.underweight}</p> : null}
          {missing.length > 0 && suggested.held !== 'minor' ? (
            <p className="health__note t-secondary">{copy.suggestion.missing(listOf(missing))}</p>
          ) : null}
          {suggestions.length > 0 ? (
            <div className="form-row">
              <PendingButton className="button--plain" pending={sending === 'suggestion'} disabled={sending === null ? taken : sending !== 'suggestion'} onClick={useSuggestion}>
                {copy.suggestion.use}
              </PendingButton>
            </div>
          ) : null}
        </FormSection>

        <FormSection>
          <SwitchRow
            label={copy.unasked.label}
            checked={data.weight_unasked}
            onChange={(on) => void send('toggle', { weight_unasked: on },() => false)}
          />
        </FormSection>
      </fieldset>
    </form>
  );
}
