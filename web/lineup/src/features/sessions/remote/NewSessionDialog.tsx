/**
 * « Nouvelle session »: a computer piloted from Lineup, a folder it allows, a branch if any,
 * the mode and the first message (`POST /sessions/remote/start`). The hub lists the session
 * at once; the dialog opens it. With `sessions_race`, "Race agents" sends the same message to
 * 2-4 runs instead (`POST /sessions/remote/races`, §8.10), with the plan's gauge and what the
 * race costs, and opens the runs side by side.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { Link, useNavigate } from 'react-router';
import { paths } from '../../../app/links';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import {
  startRace,
  startSession,
  startingMode,
  type CodingAgent,
  type MachineAgent,
  type RemoteStatus,
  type StartBaseInput,
  type StartSourceInput,
} from '../../../api/sessionsRemote';
import { useDev } from '../../dev/useDev';
import { fromIssueCopy } from './fromIssueCopy';
import { IssueTemplateDialog } from './IssueTemplateDialog';
import { baseInput, findFollowed, fromIssue, fromPullRequest, hostOf, parseSource, proposeBranch, type BaseKind } from './startSource';
import { Dialog, FieldProblem } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { raceCopy } from '../race/copy';
import '../race/race.css';
import { PlanUsageStrip } from '../usage/PlanUsageStrip';
import { remoteCopy } from './copy';
import {
  agentName,
  agentNotes,
  agentPicks,
  agentSupports,
  defaultRepo,
  machineName,
  modeLabel,
  modesFor,
  plainBranch,
  skipsEverything,
  remoteErrorText,
  sendBlocker,
  startAgents,
} from './model';
import { COMMANDS_KEY, RACES_KEY, agentsOffered, fromIssueOffered, raceOffered, trusted } from './queries';

export function NewSessionDialog({
  status,
  onClose,
  prefill,
}: {
  status: RemoteStatus;
  onClose: () => void;
  /** An issue or a pull request the page it was opened from stands on. */
  prefill?: StartSourceInput | undefined;
}) {
  const copy = remoteCopy.start;
  const from = fromIssueCopy;
  const fromOn = fromIssueOffered();
  const toast = useToast();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const ids = {
    computer: useId(),
    agent: useId(),
    agentHelp: useId(),
    model: useId(),
    effort: useId(),
    agentMode: useId(),
    repo: useId(),
    branch: useId(),
    mode: useId(),
    prompt: useId(),
    help: useId(),
    race: useId(),
    raceHelp: useId(),
    source: useId(),
    sourceHelp: useId(),
    base: useId(),
    sparse: useId(),
    another: useId(),
    anotherHelp: useId(),
  };
  const ready = status.machines.filter((machine) => machine.enabled && sendBlocker(machine) === null);
  const [machineId, setMachineId] = useState(ready[0]?.machine ?? '');
  const machine = ready.find((m) => m.machine === machineId);
  // Only the agents the computer's runner found, on a hub that names them; Claude Code otherwise.
  const offered = agentsOffered();
  const agents = startAgents(machine, offered);
  const [chosenAgent, setAgent] = useState(agents[0]?.id ?? 'claude');
  const agent = agents.some((item) => item.id === chosenAgent) ? chosenAgent : (agents[0]?.id ?? 'claude');
  const notes = agentNotes(agent, agentSupports(machine, agent));
  // What this computer offers that agent; a pick it no longer offers (another agent chosen) is dropped.
  const picks = agentPicks(machine, agent);
  const [model, setModel] = useState('');
  const [effort, setEffort] = useState('');
  const shownModel = picks.models.includes(model) ? model : '';
  const shownEffort = picks.efforts.includes(effort) ? effort : '';
  const [agentMode, setAgentMode] = useState('');
  const [repo, setRepo] = useState(defaultRepo(machine));
  const [branch, setBranch] = useState(prefill && prefill.kind === 'issue' ? proposeBranch(prefill.number, prefill.title, prefill.key) : '');
  const [branchTouched, setBranchTouched] = useState(false);
  const modes = status.permission_modes;
  const [mode, setMode] = useState(startingMode(modes, status.default_permission_mode));
  // The agent's own modes that go with the permission mode picked: the others are never offered.
  const agentModes = modesFor(picks.modes, mode);
  const shownAgentMode = agentModes.some((item) => item.id === agentMode) ? agentMode : '';
  // A mode that approves everything by itself is confirmed for this start alone, never remembered.
  const [skipOk, setSkipOk] = useState(false);
  const [text, setText] = useState('');
  const [key, setKey] = useState(newIdempotencyKey);
  // What the session starts from (feature sessions_from_issue), and where its branch starts.
  const [source, setSource] = useState<StartSourceInput | null>(fromOn ? (prefill ?? null) : null);
  const [sourceText, setSourceText] = useState(prefill?.url ?? '');
  const [baseKind, setBaseKind] = useState<BaseKind | ''>('');
  const [baseRef, setBaseRef] = useState('');
  const [another, setAnother] = useState(false);
  const [editingTemplate, setEditingTemplate] = useState(false);
  const dev = useDev();
  const followed = [
    ...(dev.data?.data.issues ?? [])
      .filter((issue) => issue.state === 'open')
      .map((issue) => ({ id: issue.id, label: `#${issue.number} ${issue.title}`, input: fromIssue(issue) })),
    ...(dev.data?.data.prs ?? [])
      .filter((pr) => pr.status === 'open' || pr.status === 'active')
      .map((pr) => ({ id: pr.id, label: `PR #${pr.number} ${pr.title}`, input: fromPullRequest(pr) }))
      .filter((item): item is { id: string; label: string; input: StartSourceInput } => item.input !== null),
  ];
  const chooseSource = (next: StartSourceInput | null, shown: string) => {
    setSource(next);
    setSourceText(shown);
    if (next && next.kind === 'issue' && !branchTouched) setBranch(proposeBranch(next.number, next.title, next.key));
    if (next && next.kind === 'pr') setBranch('');
    if (!next && !branchTouched) setBranch('');
  };
  const typeSource = (value: string) => {
    setSourceText(value);
    const parsed = parseSource(value);
    if (!parsed) return chooseSource(null, value);
    const found = findFollowed(parsed, dev.data?.data.issues ?? [], dev.data?.data.prs ?? []);
    if (found) return chooseSource(found, value);
    // An address nothing followed matches: usable, with the title typed by hand.
    const host = hostOf(value.trim());
    if (parsed.known && host && parsed.kind === 'issue') {
      return chooseSource({ kind: 'issue', number: parsed.number, url: value.trim(), title: source?.title ?? '', host }, value);
    }
    chooseSource(null, value);
  };
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  // A race (feature sessions_race): the same message to 2-4 runs, each an agent and a model.
  const racing = raceOffered();
  const [race, setRace] = useState(false);
  const [runs, setRuns] = useState<RaceRunChoice[]>([
    { agent: 'claude', model: null },
    { agent: 'claude', model: null },
  ]);
  const shownRuns = runs.map((run) => (agents.some((item) => item.id === run.agent) ? run : { agent: agents[0]?.id ?? 'claude', model: null }));

  const branchOk = plainBranch(branch);
  const sourced = fromOn && !race && source !== null;
  const baseValue = baseKind === '' ? null : baseInput(baseKind, baseRef);
  const baseAsked = fromOn && !race && baseKind !== '' && source?.kind !== 'pr';
  const baseOk = !baseAsked || (baseValue !== null && branch.trim() !== '');
  // The sparse presets of the repository's approved setup file (runner 1.16), for a worktree to make.
  const presets = machine?.repos.find((item) => item.id === repo)?.sparse ?? [];
  const presetsOn =
    presets.length > 0 && !race && source?.kind !== 'pr' && branch.trim() !== '' && agentSupports(machine, agent).repo_setup === true;
  const [sparse, setSparse] = useState('');
  const shownSparse = presetsOn && presets.includes(sparse) ? sparse : '';
  const startBase: StartBaseInput | null =
    baseAsked && baseValue ? { ...baseValue, ...(shownSparse ? { sparse: shownSparse } : {}) } : shownSparse ? { sparse: shownSparse } : null;
  const needsRunner = baseAsked || source?.kind === 'pr';
  const runnerOk = !fromOn || race || !needsRunner || agentSupports(machine, agent).start_source === true;
  const skipping = !race && skipsEverything(picks.modes, shownAgentMode);
  const canStart =
    (!skipping || skipOk) &&
    Boolean(machine) &&
    agents.length > 0 &&
    Boolean(repo) &&
    branchOk &&
    (text.trim() !== '' || sourced) &&
    baseOk &&
    runnerOk &&
    !working;

  const startRun = async () => {
    if (!machine || !canStart) return;
    setWorking(true);
    setProblem(null);
    try {
      const started = await trusted(() =>
        startRace(
          hub,
          {
            machine: machine.machine,
            repo,
            ...(branch.trim() ? { branch: branch.trim() } : {}),
            text: text.trim(),
            permission_mode: mode,
            runs: shownRuns.map((run) => ({ agent: run.agent, ...(run.model ? { model: run.model } : {}) })),
          },
          key,
        ),
      );
      toast.show({ text: raceCopy.started(machine.machine) });
      void queryClient.invalidateQueries({ queryKey: ['sessions', 'list'] });
      void queryClient.invalidateQueries({ queryKey: RACES_KEY });
      onClose();
      navigate(paths.sessionRace(started.id));
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setWorking(false);
    }
  };

  const start = async () => {
    if (race) return startRun();
    if (!machine || !canStart) return;
    setWorking(true);
    setProblem(null);
    try {
      const command = await trusted(() =>
        startSession(
          hub,
          {
            machine: machine.machine,
            repo,
            // A pull request starts on its own head branch: the hub names it.
            ...(branch.trim() && source?.kind !== 'pr' ? { branch: branch.trim() } : {}),
            ...(text.trim() ? { text: text.trim() } : {}),
            permission_mode: mode,
            // Claude Code is every hub's default: an older hub never sees the field.
            ...(agent !== 'claude' ? { agent } : {}),
            ...(shownModel ? { model: shownModel } : {}),
            ...(shownEffort ? { effort: shownEffort } : {}),
            ...(shownAgentMode && !race ? { agent_mode: shownAgentMode } : {}),
            ...(skipping && skipOk ? { confirm_skip_all: true } : {}),
            ...(sourced && source ? { source } : {}),
            ...(startBase ? { base: startBase } : {}),
          },
          key,
        ),
      );
      void queryClient.invalidateQueries({ queryKey: ['sessions', 'list'] });
      void queryClient.invalidateQueries({ queryKey: COMMANDS_KEY });
      if (another) {
        toast.show({ text: from.startedAgain(machine.machine) });
        setKey(newIdempotencyKey());
        setText('');
        setSource(null);
        // Nothing that approves everything is carried over to the next start.
        setAgentMode('');
        setSkipOk(false);
        setSourceText('');
        setBranch('');
        setBranchTouched(false);
        return;
      }
      toast.show({ text: copy.started(machine.machine) });
      onClose();
      if (command.session_id) navigate(paths.session(command.session_id));
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setWorking(false);
    }
  };

  const footer = (
    <>
      <button type="button" className="button" onClick={onClose}>
        {commonCopy.cancel}
      </button>
      <PendingButton className="button--primary" pending={working} expecting="seconds" disabled={!canStart && !working} onClick={() => void start()}>
        {race ? (working ? raceCopy.starting : raceCopy.start) : working ? copy.starting : copy.start}
      </PendingButton>
    </>
  );

  if (ready.length === 0) {
    return (
      <Dialog title={copy.title} onClose={onClose} footer={<button type="button" className="button" onClick={onClose}>{commonCopy.close}</button>}>
        <p className="t-secondary">{copy.none}</p>
        <Link to={paths.sessionsSettings()} onClick={onClose}>
          {remoteCopy.settings.title}
        </Link>
      </Dialog>
    );
  }

  return (
    <Dialog title={copy.title} onClose={onClose} footer={footer}>
      <div className="dialog__fields remote-start">
        <label className="field" htmlFor={ids.computer}>
          <span className="field__label">{copy.computer}</span>
          <select
            id={ids.computer}
            className="assistant__select"
            value={machineId}
            onChange={(event) => {
              setMachineId(event.target.value);
              setRepo(defaultRepo(ready.find((m) => m.machine === event.target.value)));
            }}
          >
            {ready.map((m) => (
              <option key={m.machine} value={m.machine}>
                {machineName(m)}
              </option>
            ))}
          </select>
        </label>
        {racing ? (
          <div className="form-row form-toggle">
            <label htmlFor={ids.race}>{raceCopy.toggle}</label>
            <input
              id={ids.race}
              type="checkbox"
              role="switch"
              checked={race}
              aria-describedby={ids.raceHelp}
              onChange={(event) => setRace(event.target.checked)}
            />
            <span className="field__help" id={ids.raceHelp}>
              {raceCopy.toggleHelp}
            </span>
          </div>
        ) : null}
        {race ? (
          <RaceRuns
            runs={shownRuns}
            agents={agents}
            onChange={setRuns}
          />
        ) : null}
        {!race && offered && (agents.length > 1 || agent !== 'claude') ? (
          <div className="field">
            <label className="field__label" htmlFor={ids.agent}>
              {remoteCopy.agent.label}
            </label>
            <select
              id={ids.agent}
              className="assistant__select"
              value={agent}
              aria-describedby={ids.agentHelp}
              onChange={(event) => setAgent(event.target.value)}
            >
              {agents.map((item) => (
                <option key={item.id} value={item.id}>
                  {agentName(item.id)}
                </option>
              ))}
            </select>
            <span className="field__help" id={ids.agentHelp}>
              {[remoteCopy.agent.help, ...notes].join(' ')}
            </span>
          </div>
        ) : null}
        {!race && picks.models.length > 0 ? (
          <label className="field" htmlFor={ids.model}>
            <span className="field__label">{remoteCopy.pick.model}</span>
            <select id={ids.model} className="assistant__select" value={shownModel} onChange={(event) => setModel(event.target.value)}>
              <option value="">{remoteCopy.pick.defaultModel}</option>
              {picks.models.map((item) => (
                <option key={item} value={item}>
                  {item}
                </option>
              ))}
            </select>
          </label>
        ) : null}
        {!race && picks.efforts.length > 0 ? (
          <label className="field" htmlFor={ids.effort}>
            <span className="field__label">{remoteCopy.pick.effort}</span>
            <select id={ids.effort} className="assistant__select" value={shownEffort} onChange={(event) => setEffort(event.target.value)}>
              <option value="">{remoteCopy.pick.defaultEffort}</option>
              {picks.efforts.map((item) => (
                <option key={item} value={item}>
                  {remoteCopy.pick.efforts[item] ?? item}
                </option>
              ))}
            </select>
          </label>
        ) : null}
        {!race && agentModes.length > 0 ? (
          <label className="field" htmlFor={ids.agentMode}>
            <span className="field__label">{remoteCopy.pick.mode}</span>
            <select
              id={ids.agentMode}
              className="assistant__select"
              value={shownAgentMode}
              onChange={(event) => {
                setAgentMode(event.target.value);
                setSkipOk(false);
              }}
            >
              <option value="">{remoteCopy.pick.defaultMode}</option>
              {agentModes.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.kind === 'skip' ? `${item.name} (${remoteCopy.pick.skipTag})` : item.name}
                </option>
              ))}
            </select>
          </label>
        ) : null}
        {!race && skipping ? (
          <label className="field field--check">
            <input type="checkbox" checked={skipOk} onChange={(event) => setSkipOk(event.target.checked)} />
            <span>{remoteCopy.pick.skipConfirm}</span>
          </label>
        ) : null}
        <label className="field" htmlFor={ids.repo}>
          <span className="field__label">{copy.repo}</span>
          {machine && machine.repos.length > 0 ? (
            <select id={ids.repo} className="assistant__select" value={repo} onChange={(event) => setRepo(event.target.value)}>
              {machine.repos.map((item) => (
                <option key={item.id} value={item.id}>
                  {item.default ? copy.repoDefault(item.id) : item.id}
                </option>
              ))}
            </select>
          ) : (
            <span id={ids.repo} className="t-secondary">
              {copy.noRepos}
            </span>
          )}
        </label>
        {fromOn && !race ? (
          <div className="field">
            <label className="field__label" htmlFor={ids.source}>
              {from.source}
            </label>
            <input
              id={ids.source}
              className="field__input t-mono"
              value={sourceText}
              onChange={(event) => typeSource(event.target.value)}
              aria-describedby={ids.sourceHelp}
              autoComplete="off"
              spellCheck={false}
              placeholder={from.sourcePlaceholder}
            />
            {followed.length > 0 ? (
              <select
                className="assistant__select"
                aria-label={from.sourceFollowed}
                value=""
                onChange={(event) => {
                  const found = followed.find((item) => item.id === event.target.value);
                  if (found) chooseSource(found.input, found.input.url);
                }}
              >
                <option value="">{from.sourcePick}</option>
                {followed.map((item) => (
                  <option key={item.id} value={item.id}>
                    {item.label}
                  </option>
                ))}
              </select>
            ) : null}
            {source ? (
              <>
                <span className="t-caption">{source.key ? from.sessionFromKey(source.key) : from.sessionFrom(source.kind, source.number)}</span>
                <input
                  className="field__input"
                  aria-label={from.sourceTitle}
                  value={source.title}
                  maxLength={200}
                  onChange={(event) => {
                    const title = event.target.value;
                    setSource({ ...source, title });
                    if (source.kind === 'issue' && !branchTouched) setBranch(proposeBranch(source.number, title, source.key));
                  }}
                />
                {source.body !== undefined ? (
                  <>
                    <textarea
                      className="field__input field__input--area"
                      rows={4}
                      maxLength={4000}
                      aria-label={from.sourceBody}
                      value={source.body}
                      onChange={(event) => setSource({ ...source, body: event.target.value })}
                    />
                    <span className="field__help">{from.sourceBodyHelp}</span>
                  </>
                ) : null}
              </>
            ) : sourceText.trim() !== '' ? (
              <span className="field__help">{from.sourceUnknown}</span>
            ) : null}
            <span className="field__help" id={ids.sourceHelp}>
              {source?.kind === 'pr' ? from.prHead(source.head ?? '') : from.sourceHelp}
            </span>
            {source?.kind === 'pr' ? <span className="field__help">{from.prFork}</span> : null}
            {source?.kind === 'issue' && repo ? (
              <button type="button" className="button button--plain" onClick={() => setEditingTemplate(true)}>
                {from.template}
              </button>
            ) : null}
          </div>
        ) : null}
        {source?.kind === 'pr' && !race ? null : (
        <div className="field">
          <label className="field__label" htmlFor={ids.branch}>
            {race ? raceCopy.branchPrefix : copy.branch}
          </label>
          <input
            id={ids.branch}
            className="field__input t-mono"
            value={branch}
            onChange={(event) => {
              setBranch(event.target.value);
              setBranchTouched(true);
            }}
            aria-describedby={ids.help}
            aria-invalid={!branchOk || undefined}
            autoComplete="off"
            spellCheck={false}
            placeholder="feat/export/csv"
          />
          <span className="field__help" id={ids.help}>
            {!branchOk
              ? remoteCopy.error.branch
              : race
                ? raceCopy.branchPrefixHelp
                : sourced && !branchTouched && branch
                  ? from.proposed
                  : copy.branchHelp}
          </span>
        </div>
        )}
        {fromOn && !race && source?.kind !== 'pr' ? (
          <div className="field">
            <label className="field__label" htmlFor={ids.base}>
              {from.base}
            </label>
            <select
              id={ids.base}
              className="assistant__select"
              value={baseKind}
              onChange={(event) => setBaseKind(event.target.value as BaseKind | '')}
            >
              <option value="">{from.baseCurrent}</option>
              <option value="default">{from.baseDefault}</option>
              <option value="branch">{from.baseBranch}</option>
              <option value="commit">{from.baseCommit}</option>
            </select>
            {baseKind === 'branch' || baseKind === 'commit' ? (
              <input
                className="field__input t-mono"
                aria-label={baseKind === 'branch' ? from.baseRef : from.baseCommitRef}
                placeholder={baseKind === 'branch' ? from.baseRef : from.baseCommitRef}
                value={baseRef}
                onChange={(event) => setBaseRef(event.target.value)}
                aria-invalid={baseValue === null || undefined}
                autoComplete="off"
                spellCheck={false}
              />
            ) : null}
            {baseKind !== '' && baseValue === null ? <span className="field__help">{from.baseBad}</span> : null}
            {baseKind !== '' && branch.trim() === '' ? <span className="field__help">{from.baseNeedsBranch}</span> : null}
          </div>
        ) : null}
        {!runnerOk ? <p className="field__help" role="alert">{from.baseOld}</p> : null}
        {presetsOn ? (
          <div className="field">
            <label className="field__label" htmlFor={ids.sparse}>
              {from.sparse}
            </label>
            <select id={ids.sparse} className="assistant__select" value={shownSparse} onChange={(event) => setSparse(event.target.value)}>
              <option value="">{from.sparseAll}</option>
              {presets.map((name) => (
                <option key={name} value={name}>
                  {name}
                </option>
              ))}
            </select>
            <span className="field__help">{from.sparseHelp}</span>
          </div>
        ) : null}
        <label className="field" htmlFor={ids.mode}>
          <span className="field__label">{remoteCopy.mode.label}</span>
          <select id={ids.mode} className="assistant__select" value={mode} onChange={(event) => setMode(event.target.value)}>
            {modes.map((value) => (
              <option key={value} value={value}>
                {modeLabel(value)}
              </option>
            ))}
          </select>
        </label>
        <label className="field" htmlFor={ids.prompt}>
          <span className="field__label">{copy.prompt}</span>
          <textarea
            id={ids.prompt}
            className="field__input field__input--area"
            rows={5}
            value={text}
            onChange={(event) => setText(event.target.value)}
            maxLength={20000}
            data-autofocus
          />
        </label>
        {fromOn && !race ? (
          <div className="form-row form-toggle">
            <label htmlFor={ids.another}>{from.another}</label>
            <input
              id={ids.another}
              type="checkbox"
              role="switch"
              checked={another}
              aria-describedby={ids.anotherHelp}
              onChange={(event) => setAnother(event.target.checked)}
            />
            <span className="field__help" id={ids.anotherHelp}>
              {from.anotherHelp}
            </span>
          </div>
        ) : null}
        {editingTemplate ? <IssueTemplateDialog repo={repo} onClose={() => setEditingTemplate(false)} /> : null}
        {race ? (
          <div className="race-cost" role="note">
            <p className="t-footnote">{raceCopy.cost(shownRuns.length)}</p>
            <PlanUsageStrip />
          </div>
        ) : null}
        <FieldProblem text={problem} />
      </div>
    </Dialog>
  );
}

export interface RaceRunChoice {
  agent: CodingAgent;
  model: string | null;
}

const MAX_RUNS = 4;
const MIN_RUNS = 2;

/** Each run of a race: an agent the computer has, and one of the models it offers for it. */
function RaceRuns({
  runs,
  agents,
  onChange,
}: {
  runs: RaceRunChoice[];
  agents: MachineAgent[];
  onChange: (runs: RaceRunChoice[]) => void;
}) {
  const set = (index: number, change: Partial<RaceRunChoice>) =>
    onChange(runs.map((run, i) => (i === index ? { ...run, ...change } : run)));
  return (
    <fieldset className="field race-runs">
      <legend className="field__label">{raceCopy.toggle}</legend>
      {runs.map((run, index) => {
        const models = agents.find((item) => item.id === run.agent)?.models ?? [];
        return (
          <div key={index} className="race-runs__row">
            <span className="t-caption">{raceCopy.run(index + 1)}</span>
            <select
              className="assistant__select"
              aria-label={raceCopy.agent(index + 1)}
              value={run.agent}
              onChange={(event) => set(index, { agent: event.target.value, model: null })}
            >
              {agents.map((item) => (
                <option key={item.id} value={item.id}>
                  {agentName(item.id)}
                </option>
              ))}
            </select>
            <select
              className="assistant__select"
              aria-label={raceCopy.model(index + 1)}
              value={run.model ?? ''}
              onChange={(event) => set(index, { model: event.target.value || null })}
            >
              <option value="">{raceCopy.defaultModel}</option>
              {models.map((model) => (
                <option key={model} value={model}>
                  {model}
                </option>
              ))}
            </select>
            {runs.length > MIN_RUNS ? (
              <button
                type="button"
                className="button button--plain"
                aria-label={raceCopy.removeRun(index + 1)}
                onClick={() => onChange(runs.filter((_, i) => i !== index))}
              >
                −
              </button>
            ) : null}
          </div>
        );
      })}
      {runs.length < MAX_RUNS ? (
        <button
          type="button"
          className="button button--plain"
          onClick={() => onChange([...runs, { agent: agents[0]?.id ?? 'claude', model: null }])}
        >
          {raceCopy.addRun}
        </button>
      ) : null}
    </fieldset>
  );
}
