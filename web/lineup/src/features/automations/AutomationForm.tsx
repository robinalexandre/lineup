/**
 * Creating or changing an automation (docs/hub-api.md §34): its name and prompt, where it goes (a
 * session on a ready computer, or a coding job) and when (a schedule, a failed check, a label, its
 * webhook). A target or a trigger the hub cannot run now is shown disabled with why. The sheet
 * waits for the hub's answer: a field it refuses (422) is named under that field, a browser's
 * passkey check runs once, and a webhook's secret comes back only in that answer.
 */

import { useId, useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import {
  changeAutomation,
  createAutomation,
  TRIGGER_KINDS,
  type Automation,
  type AutomationList,
  type AutomationSpec,
  type SavedAutomation,
  type TargetKind,
  type TriggerKind,
} from '../../api/automations';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { startingMode } from '../../api/sessionsRemote';
import { paths } from '../../app/links';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { modeLabel, plainBranch } from '../sessions/remote/model';
import { remoteOffered, trusted, useRemoteStatus } from '../sessions/remote/queries';
import { automationsCopy as copy } from './copy';
import {
  automationErrorText,
  changedParts,
  cronLooksRight,
  cronOf,
  fieldOf,
  fieldText,
  firedByEvent,
  parseTime,
  plainName,
  plainRepo,
  scheduleFormOf,
  SCHEDULE_PRESETS,
  specOf,
  weekdayName,
  type FormField,
  type ScheduleForm,
  type SchedulePreset,
} from './model';

/** Monday first, as a week reads. */
const WEEK = [1, 2, 3, 4, 5, 6, 0];

export function AutomationForm({
  list,
  automation,
  onClose,
  onSaved,
}: {
  list: AutomationList;
  /** The one changed; none for a new one. */
  automation?: Automation;
  onClose: () => void;
  onSaved: (saved: SavedAutomation) => void;
}) {
  const words = copy.form;
  const id = useId();
  const ids = (name: string) => `${id}-${name}`;
  const remote = useRemoteStatus();
  const machines = (remote.data?.machines ?? []).filter((machine) => machine.ready);
  const sessionsHere = list.targets.session && remoteOffered();

  const target = automation?.target;
  const trigger = automation?.trigger;
  const [name, setName] = useState(automation?.name ?? '');
  const [prompt, setPrompt] = useState(automation?.prompt ?? '');
  const [targetKind, setTargetKind] = useState<TargetKind>(
    target?.kind === 'job' ? 'job' : target?.kind === 'session' || sessionsHere || !list.targets.job ? 'session' : 'job',
  );
  // Empty until picked: the computers arrive after the sheet opens, so the first ready one stands in.
  const [pickedMachine, setMachine] = useState(target?.kind === 'session' ? target.machine : '');
  const machine = pickedMachine || (machines[0]?.machine ?? '');
  const offered = machines.find((m) => m.machine === machine);
  const firstFolder = (m: typeof offered) => m?.repos.find((repo) => repo.default)?.id ?? m?.repos[0]?.id ?? '';
  const [pickedFolder, setFolder] = useState(target?.kind === 'session' ? target.repo : '');
  const folder = pickedFolder || firstFolder(offered);
  const [branch, setBranch] = useState(target?.kind === 'session' ? (target.branch ?? '') : '');
  const [mode, setMode] = useState(
    target?.kind === 'session' ? target.mode : startingMode(list.session_modes, list.default_session_mode),
  );
  const [jobRepo, setJobRepo] = useState(target?.kind === 'job' ? target.repo : '');
  const [complexity, setComplexity] = useState(target?.kind === 'job' ? target.complexity : 'normal');
  const firstTrigger = TRIGGER_KINDS.find((kind) => list.triggers[kind]) ?? 'schedule';
  const [triggerKind, setTriggerKind] = useState<TriggerKind>(trigger && trigger.kind !== 'other' ? trigger.kind : firstTrigger);
  const [schedule, setSchedule] = useState<ScheduleForm>(scheduleFormOf(trigger?.kind === 'schedule' ? trigger.cron : null));
  const [triggerRepo, setTriggerRepo] = useState(trigger?.kind === 'check_failed' || trigger?.kind === 'issue_labeled' ? trigger.repo : '');
  const [check, setCheck] = useState(trigger?.kind === 'check_failed' ? (trigger.check ?? '') : '');
  const [label, setLabel] = useState(trigger?.kind === 'issue_labeled' ? trigger.label : '');
  const [key] = useState(newIdempotencyKey);
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [refused, setRefused] = useState<{ field: FormField; text: string } | null>(null);

  /** The machines offered: the ready ones, and the one already chosen even when it is not ready now. */
  const machineChoices = machines.map((m) => m.machine);
  if (machine && !machineChoices.includes(machine)) machineChoices.unshift(machine);
  const folderChoices = offered ? offered.repos.map((repo) => repo.id) : [];
  if (folder && !folderChoices.includes(folder)) folderChoices.unshift(folder);

  const cron = triggerKind === 'schedule' ? cronOf(schedule) : null;
  const spec = ((): AutomationSpec | null => {
    if (!name.trim() || !prompt.trim()) return null;
    let targetSpec: AutomationSpec['target'];
    if (targetKind === 'session') {
      if (!machine || !folder || !plainBranch(branch)) return null;
      targetSpec = { kind: 'session', machine, repo: folder, branch: branch.trim() || null, mode };
    } else {
      if (!plainRepo(jobRepo)) return null;
      targetSpec = { kind: 'job', repo: jobRepo.trim(), complexity };
    }
    let triggerSpec: AutomationSpec['trigger'];
    if (triggerKind === 'schedule') {
      if (!cron) return null;
      triggerSpec = { kind: 'schedule', cron };
    } else if (triggerKind === 'check_failed') {
      if (!plainRepo(triggerRepo) || (check.trim() !== '' && !plainName(check))) return null;
      triggerSpec = { kind: 'check_failed', repo: triggerRepo.trim(), check: check.trim() || null };
    } else if (triggerKind === 'issue_labeled') {
      if (!plainRepo(triggerRepo) || !plainName(label)) return null;
      triggerSpec = { kind: 'issue_labeled', repo: triggerRepo.trim(), label: label.trim() };
    } else {
      triggerSpec = { kind: 'webhook' };
    }
    return { name: name.trim(), prompt: prompt.trim(), target: targetSpec, trigger: triggerSpec };
  })();

  const targetOff = (kind: TargetKind) => (kind === 'session' ? !sessionsHere : !list.targets.job);
  const triggerOff = (kind: TriggerKind) => !list.triggers[kind];
  const canSave = spec !== null && !targetOff(targetKind) && !triggerOff(triggerKind);

  const save = async () => {
    if (!spec || !canSave) return;
    setWorking(true);
    setProblem(null);
    setRefused(null);
    try {
      if (automation) {
        const change = changedParts(specOf(automation), spec);
        if (Object.keys(change).length === 0) {
          onClose();
          return;
        }
        onSaved(await trusted(() => changeAutomation(hub, automation.id, change)));
      } else {
        onSaved(await trusted(() => createAutomation(hub, spec, key)));
      }
    } catch (error) {
      const field = isHubError(error, 'invalid') ? fieldOf(error.field, targetKind) : null;
      if (field) setRefused({ field, text: fieldText(field) });
      else setProblem(automationErrorText(error, list.limits.automations));
    } finally {
      setWorking(false);
    }
  };

  /** The line under a field: what the hub refused, else what is wrong as typed. */
  const under = (field: FormField, wrong: boolean) => (
    <FieldProblem text={refused?.field === field ? refused.text : wrong ? fieldText(field) : null} />
  );

  const footer = (
    <>
      <button type="button" className="button" onClick={onClose}>
        {commonCopy.cancel}
      </button>
      <PendingButton
        className="button--primary"
        pending={working}
        expecting="seconds"
        disabled={!canSave}
        stage={automation ? words.saving : words.creating}
        stages={[automation ? words.saving : words.creating]}
        onClick={() => void save()}
      >
        {automation ? words.save : words.create}
      </PendingButton>
    </>
  );

  return (
    <Dialog title={automation ? words.editTitle : words.createTitle} onClose={onClose} footer={footer}>
      <div className="automation-form">
        <Field id={ids('name')} label={words.name}>
          <input
            id={ids('name')}
            className="field__input"
            value={name}
            maxLength={list.limits.name}
            placeholder={words.namePlaceholder}
            onChange={(event) => setName(event.target.value)}
            data-autofocus
            autoComplete="off"
          />
          {under('name', false)}
        </Field>
        <Field id={ids('prompt')} label={words.prompt} help={words.promptHelp}>
          <textarea
            id={ids('prompt')}
            className="field__input field__input--area"
            rows={5}
            value={prompt}
            maxLength={list.limits.prompt}
            onChange={(event) => setPrompt(event.target.value)}
          />
          {under('prompt', false)}
        </Field>

        <Choices
          legend={words.target}
          name={ids('target')}
          value={targetKind}
          options={[
            { value: 'session', label: words.targetSession, off: targetOff('session') ? words.unavailable.session! : null },
            { value: 'job', label: words.targetJob, off: targetOff('job') ? words.unavailable.job! : null },
          ]}
          onChange={(value) => setTargetKind(value as TargetKind)}
        />

        {targetKind === 'session' && !targetOff('session') ? (
          machineChoices.length === 0 ? (
            <p className="t-secondary automation-form__note">
              {words.noComputer}{' '}
              <Link to={paths.sessionsSettings()} onClick={onClose}>
                {words.sessionsSettings}
              </Link>
            </p>
          ) : (
            <>
              <Field id={ids('machine')} label={words.computer}>
                <select
                  id={ids('machine')}
                  className="assistant__select"
                  value={machine}
                  onChange={(event) => {
                    setMachine(event.target.value);
                    setFolder(firstFolder(machines.find((m) => m.machine === event.target.value)));
                  }}
                >
                  {machineChoices.map((choice) => (
                    <option key={choice} value={choice}>
                      {choice}
                    </option>
                  ))}
                </select>
                {under('machine', false)}
              </Field>
              <Field id={ids('folder')} label={words.folder}>
                {folderChoices.length > 0 ? (
                  <select id={ids('folder')} className="assistant__select" value={folder} onChange={(event) => setFolder(event.target.value)}>
                    {folderChoices.map((choice) => (
                      <option key={choice} value={choice}>
                        {choice}
                      </option>
                    ))}
                  </select>
                ) : (
                  <span id={ids('folder')} className="t-secondary">
                    {words.noFolders}
                  </span>
                )}
                {under('folder', false)}
              </Field>
              <Field id={ids('branch')} label={words.branch} help={plainBranch(branch) ? words.branchHelp : undefined}>
                <input
                  id={ids('branch')}
                  className="field__input t-mono"
                  value={branch}
                  onChange={(event) => setBranch(event.target.value)}
                  aria-invalid={!plainBranch(branch) || undefined}
                  autoComplete="off"
                  spellCheck={false}
                  placeholder="chore/deps"
                />
                {under('branch', !plainBranch(branch))}
              </Field>
              <Field id={ids('mode')} label={words.mode}>
                <select id={ids('mode')} className="assistant__select" value={mode} onChange={(event) => setMode(event.target.value)}>
                  {list.session_modes.map((value) => (
                    <option key={value} value={value}>
                      {modeLabel(value)}
                    </option>
                  ))}
                </select>
                {under('mode', false)}
              </Field>
            </>
          )
        ) : null}

        {targetKind === 'job' && !targetOff('job') ? (
          <>
            <Field id={ids('repo')} label={words.repo} help={words.jobRepoHelp}>
              <input
                id={ids('repo')}
                className="field__input t-mono"
                value={jobRepo}
                onChange={(event) => setJobRepo(event.target.value)}
                aria-invalid={(jobRepo.trim() !== '' && !plainRepo(jobRepo)) || undefined}
                autoComplete="off"
                spellCheck={false}
                placeholder="owner/name"
              />
              {under('repo', jobRepo.trim() !== '' && !plainRepo(jobRepo))}
            </Field>
            <Field id={ids('complexity')} label={words.complexity}>
              <select id={ids('complexity')} className="assistant__select" value={complexity} onChange={(event) => setComplexity(event.target.value)}>
                {list.complexities.map((value) => (
                  <option key={value} value={value}>
                    {words.complexities[value] ?? value}
                  </option>
                ))}
              </select>
              {under('complexity', false)}
            </Field>
          </>
        ) : null}

        <Choices
          legend={words.trigger}
          name={ids('trigger')}
          value={triggerKind}
          options={TRIGGER_KINDS.map((kind) => ({
            value: kind,
            label: words.triggers[kind] ?? kind,
            off: triggerOff(kind) ? (words.unavailable[kind] ?? null) : null,
          }))}
          onChange={(value) => setTriggerKind(value as TriggerKind)}
        />

        {triggerKind === 'schedule' && !triggerOff('schedule') ? (
          <ScheduleFields
            ids={ids}
            schedule={schedule}
            onChange={setSchedule}
            perHour={list.limits.runs_per_hour}
            timezone={list.timezone}
            problem={refused?.field === 'cron' ? refused.text : null}
          />
        ) : null}

        {(triggerKind === 'check_failed' || triggerKind === 'issue_labeled') && !triggerOff(triggerKind) ? (
          <>
            <Field
              id={ids('trigger-repo')}
              label={words.repo}
              help={triggerKind === 'check_failed' ? words.checkRepoHelp : words.labelRepoHelp}
            >
              <input
                id={ids('trigger-repo')}
                className="field__input t-mono"
                value={triggerRepo}
                onChange={(event) => setTriggerRepo(event.target.value)}
                aria-invalid={(triggerRepo.trim() !== '' && !plainRepo(triggerRepo)) || undefined}
                autoComplete="off"
                spellCheck={false}
                placeholder="owner/name"
              />
              {under('triggerRepo', triggerRepo.trim() !== '' && !plainRepo(triggerRepo))}
            </Field>
            {triggerKind === 'check_failed' ? (
              <Field id={ids('check')} label={words.check} help={words.checkHelp}>
                <input
                  id={ids('check')}
                  className="field__input t-mono"
                  value={check}
                  onChange={(event) => setCheck(event.target.value)}
                  autoComplete="off"
                  spellCheck={false}
                />
                {under('check', check.trim() !== '' && !plainName(check))}
              </Field>
            ) : (
              <Field id={ids('label')} label={words.label}>
                <input
                  id={ids('label')}
                  className="field__input t-mono"
                  value={label}
                  onChange={(event) => setLabel(event.target.value)}
                  autoComplete="off"
                  spellCheck={false}
                />
                {under('label', label.trim() !== '' && !plainName(label))}
              </Field>
            )}
          </>
        ) : null}

        {triggerKind === 'webhook' && !triggerOff('webhook') ? <p className="t-footnote t-secondary automation-form__note">{words.webhookHelp}</p> : null}

        {targetKind === 'session' && firedByEvent(triggerKind) ? (
          <p className="t-footnote t-secondary automation-form__note">{words.eventMode}</p>
        ) : null}
        {automation ? null : <p className="t-footnote automation-form__note">{words.createdOff}</p>}
        <FieldProblem text={problem} />
      </div>
    </Dialog>
  );
}

function Field({ id, label, help, children }: { id: string; label: string; help?: string | undefined; children: ReactNode }) {
  return (
    <div className="field">
      <label className="field__label" htmlFor={id}>
        {label}
      </label>
      {children}
      {help ? <span className="field__help">{help}</span> : null}
    </div>
  );
}

function Choices({
  legend,
  name,
  value,
  options,
  onChange,
}: {
  legend: string;
  name: string;
  value: string;
  options: { value: string; label: string; off: string | null }[];
  onChange: (value: string) => void;
}) {
  return (
    <fieldset className="automation-form__choices">
      <legend className="field__label">{legend}</legend>
      {options.map((option) => (
        <label key={option.value} className={`automation-form__choice${option.off ? ' automation-form__choice--off' : ''}`}>
          <input
            type="radio"
            name={name}
            value={option.value}
            checked={value === option.value}
            disabled={Boolean(option.off)}
            onChange={() => onChange(option.value)}
          />
          <span>
            {option.label}
            {option.off ? <span className="t-footnote t-secondary automation-form__why">{option.off}</span> : null}
          </span>
        </label>
      ))}
    </fieldset>
  );
}

function ScheduleFields({
  ids,
  schedule,
  onChange,
  perHour,
  timezone,
  problem,
}: {
  ids: (name: string) => string;
  schedule: ScheduleForm;
  onChange: (next: ScheduleForm) => void;
  perHour: number;
  timezone: string | null;
  problem: string | null;
}) {
  const words = copy.form;
  const timeWrong = schedule.preset !== 'custom' && parseTime(schedule.time) === null;
  const cronWrong = schedule.preset === 'custom' && schedule.cron.trim() !== '' && !cronLooksRight(schedule.cron);
  return (
    <>
      <Field id={ids('preset')} label={words.frequency}>
        <select
          id={ids('preset')}
          className="assistant__select"
          value={schedule.preset}
          onChange={(event) => {
            const preset = event.target.value as SchedulePreset;
            const shown = preset === 'custom' && schedule.preset !== 'custom' ? cronOf(schedule) : null;
            onChange({ ...schedule, preset, cron: shown ?? schedule.cron });
          }}
        >
          {SCHEDULE_PRESETS.map((preset) => (
            <option key={preset} value={preset}>
              {words.presets[preset]}
            </option>
          ))}
        </select>
      </Field>
      {schedule.preset === 'weekly' ? (
        <Field id={ids('day')} label={words.day}>
          <select
            id={ids('day')}
            className="assistant__select"
            value={schedule.day}
            onChange={(event) => onChange({ ...schedule, day: Number(event.target.value) })}
          >
            {WEEK.map((day) => (
              <option key={day} value={day}>
                {weekdayName(day)}
              </option>
            ))}
          </select>
        </Field>
      ) : null}
      {schedule.preset === 'custom' ? (
        <Field id={ids('cron')} label={words.cron} help={words.cronHelp(perHour)}>
          <input
            id={ids('cron')}
            className="field__input t-mono"
            value={schedule.cron}
            onChange={(event) => onChange({ ...schedule, cron: event.target.value })}
            aria-invalid={cronWrong || undefined}
            autoComplete="off"
            spellCheck={false}
            placeholder="0 3 * * *"
          />
          <FieldProblem text={problem ?? (cronWrong ? words.field.cron : null)} />
        </Field>
      ) : (
        <Field id={ids('time')} label={words.time}>
          <input
            id={ids('time')}
            type="time"
            className="field__input"
            value={schedule.time}
            onChange={(event) => onChange({ ...schedule, time: event.target.value })}
            aria-invalid={timeWrong || undefined}
          />
          <FieldProblem text={problem ?? (timeWrong ? words.field.time : null)} />
        </Field>
      )}
      {timezone ? <p className="t-footnote t-secondary automation-form__note">{words.timezone(timezone)}</p> : null}
    </>
  );
}
