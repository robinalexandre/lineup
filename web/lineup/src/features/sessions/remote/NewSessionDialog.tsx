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
} from '../../../api/sessionsRemote';
import { Dialog, FieldProblem } from '../../../design/Dialog';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { raceCopy } from '../race/copy';
import '../race/race.css';
import { PlanUsageStrip } from '../usage/PlanUsageStrip';
import { remoteCopy } from './copy';
import {
  agentName,
  agentNotes,
  agentSupports,
  defaultRepo,
  machineName,
  modeLabel,
  plainBranch,
  remoteErrorText,
  sendBlocker,
  startAgents,
} from './model';
import { COMMANDS_KEY, RACES_KEY, agentsOffered, raceOffered, trusted } from './queries';

export function NewSessionDialog({ status, onClose }: { status: RemoteStatus; onClose: () => void }) {
  const copy = remoteCopy.start;
  const toast = useToast();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const ids = {
    computer: useId(),
    agent: useId(),
    agentHelp: useId(),
    repo: useId(),
    branch: useId(),
    mode: useId(),
    prompt: useId(),
    help: useId(),
    race: useId(),
    raceHelp: useId(),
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
  const [repo, setRepo] = useState(defaultRepo(machine));
  const [branch, setBranch] = useState('');
  const modes = status.permission_modes;
  const [mode, setMode] = useState(startingMode(modes, status.default_permission_mode));
  const [text, setText] = useState('');
  const [key] = useState(newIdempotencyKey);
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
  const canStart =
    Boolean(machine) && agents.length > 0 && Boolean(repo) && branchOk && text.trim() !== '' && !working;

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
            ...(branch.trim() ? { branch: branch.trim() } : {}),
            text: text.trim(),
            permission_mode: mode,
            // Claude Code is every hub's default: an older hub never sees the field.
            ...(agent !== 'claude' ? { agent } : {}),
          },
          key,
        ),
      );
      toast.show({ text: copy.started(machine.machine) });
      void queryClient.invalidateQueries({ queryKey: ['sessions', 'list'] });
      void queryClient.invalidateQueries({ queryKey: COMMANDS_KEY });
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
      <button type="button" className="button button--primary" disabled={!canStart} onClick={() => void start()}>
        {race ? (working ? raceCopy.starting : raceCopy.start) : working ? copy.starting : copy.start}
      </button>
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
        <div className="field">
          <label className="field__label" htmlFor={ids.branch}>
            {race ? raceCopy.branchPrefix : copy.branch}
          </label>
          <input
            id={ids.branch}
            className="field__input t-mono"
            value={branch}
            onChange={(event) => setBranch(event.target.value)}
            aria-describedby={ids.help}
            aria-invalid={!branchOk || undefined}
            autoComplete="off"
            spellCheck={false}
            placeholder="feat/export/csv"
          />
          <span className="field__help" id={ids.help}>
            {!branchOk ? remoteCopy.error.branch : race ? raceCopy.branchPrefixHelp : copy.branchHelp}
          </span>
        </div>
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
