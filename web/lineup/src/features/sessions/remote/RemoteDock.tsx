/**
 * Under an open transcript (docs/sessions.md, "From the app"): the permission prompts and
 * questions waiting for the user, the messages sent from Lineup with where each stands, and
 * the composer when the session's computer is piloted from Lineup.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState, type ClipboardEvent, type KeyboardEvent } from 'react';
import { Link } from 'react-router';
import { paths } from '../../../app/links';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import type { SessionSummary } from '../../../api/overview';
import {
  answerPrompt,
  cancelCommand,
  cancelCommandRequest,
  sendShell,
  sendToSession,
  startingMode,
  type ActivityItem,
  type AgentMode,
  type Answer,
  type ImageUpload,
  type RemoteCommand,
  type RemoteMachine,
  type RemotePrompt,
} from '../../../api/sessionsRemote';
import { StatusGlyph } from '../../../design/components';
import { AllowConfirm } from './AllowConfirm';
import { commonCopy } from '../../../shared/copy';
import { CONFIRM_ALLOW_EVENT, modLabel } from '../../../shell/sessionKeys';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { useOptimistic } from '../../../shared/optimistic';
import { useToast } from '../../../shared/toast';
import { commandWorkStatus } from '../../../shared/workStatus';
import { onMention, takeMentions, withMentions } from '../files/mention';
import { onDraft, takeDraft, withDraft } from '../rewind/draft';
import { Glyph } from '../Glyph';
import { placeOf } from '../model';
import { remoteCopy } from './copy';
import { MarkupEditor } from './MarkupEditor';
import { MAX_MESSAGE_CHARS, notesText, withNotes, type Mark } from './markup';
import type { Flattened } from './markupDraw';
import {
  answersOf,
  base64Of,
  commandStateText,
  DEFAULT_SHELL_TIMEOUT,
  defaultDecision,
  entersShell,
  IMAGE_TYPES,
  imageProblem,
  isActive,
  isShellPrompt,
  limitLabel,
  liveView,
  MAX_IMAGES,
  MAX_SHELL_COMMAND,
  machineName,
  openInTerminal,
  minutesLeft,
  modeLabel,
  offersSessionScope,
  promptChanged,
  promptTitle,
  remoteErrorText,
  RUNNER_WITH_IMAGES,
  sendBlocker,
  serverCode,
  SHELL_TIMEOUTS,
  shellBlocker,
  terminalBlocker,
  shownCommands,
  sniffImage,
  toggled,
  versionAtLeast,
  agentNotes,
  agentPicks,
  agentSupports,
  contextPercent,
  CONTEXT_WARN,
  latestPick,
  decideAgentMode,
  modesFor,
  pickedLine,
  sameApproval,
  skipsEverything,
  sessionAgent,
  type AgentModePick,
  type QuestionPick,
  type SkipApproval,
} from './model';
import {
  agentsOffered,
  COMMANDS_KEY,
  PROMPTS_KEY,
  queueOffered,
  quickCommandsOffered,
  shellOffered,
  terminalOffered,
  STATUS_KEY,
  takeOverOffered,
  trusted,
  useLiveActivity,
  useRemoteStatus,
  useSessionCommands,
  useSessionPrompts,
} from './queries';
import { ContinueButton, QueueActions, waitingOf } from './QueueActions';
import { QuickCommandBar } from './QuickCommands';
import { ShellConfirmDialog } from './ShellConfirmDialog';
import { offersSessionGit } from '../../../api/sessionGit';
import { GitDialog } from '../git/GitDialog';
import { gitCopy } from '../git/copy';
import { TerminalDialog } from './TerminalDialog';
import { terminalCopy } from './terminalCopy';
import { takeOverAgreed, TakeOverDialog } from './TakeOver';
import { promptHistory, rememberPrompt, stepRecall, withQuote, withSpoken, type Recall } from './composerAids';
import { QuoteButton } from './QuoteButton';
import { useDictation } from './useDictation';
import { aidsCopy } from '../aids/copy';
import { withPrompt } from '../aids/model';
import { SavedPromptsMenu } from '../aids/SavedPrompts';
import { useAidsMenu } from '../aids/useAidsMenu';
import '../aids/aids.css';
import './remote.css';

/** An image picked in the composer, ready to send. */
interface PickedImage {
  name: string;
  media_type: string;
  data: string;
  /** Kept once the image is marked up, so cancelling a later edit, or clearing, gets it back. */
  original?: { media_type: string; data: string };
  marks?: Mark[];
}

export function RemoteDock({
  sessionId,
  session,
  onActivity,
}: {
  sessionId: string;
  session: SessionSummary | undefined;
  /** Called while a message runs and once it ended: the transcript reads its tail again. */
  onActivity?: () => void;
}) {
  const status = useRemoteStatus(true);
  const available = Boolean(status.data);
  const machine = session ? status.data?.machines.find((m) => m.machine === session.machine) : undefined;
  const commands = useSessionCommands(sessionId, available);
  const running = (commands.data ?? []).some(isActive);
  const prompts = useSessionPrompts(sessionId, available, running);

  const wasActive = useRef(false);
  const activity = useRef(onActivity);
  activity.current = onActivity;
  useEffect(() => {
    if (!commands.data) return;
    if (running || wasActive.current) activity.current?.();
    wasActive.current = running;
  }, [commands.dataUpdatedAt, running]);
  const live = useLiveActivity(sessionId, available, () => activity.current?.());

  if (!available || !status.data) return null;
  const pending = (prompts.data ?? []).filter((prompt) => prompt.state === 'pending');
  const shown = shownCommands(commands.data ?? []);
  const waiting = waitingOf(commands.data ?? []);
  const composer = machine?.enabled ? machine : null;
  if (pending.length === 0 && shown.length === 0 && !composer) return null;
  // The activity route answering means a hub that takes images and "send now"; the runner must too.
  const newer = live.supported === true && versionAtLeast(machine?.runner_version ?? null, RUNNER_WITH_IMAGES);
  const turnRunning = (commands.data ?? []).some((command) => command.state === 'running');
  // Another agent than Claude Code takes only what its runner says it can: never offered otherwise.
  const agent = sessionAgent(session?.agent, agentsOffered());
  const supports = agentSupports(machine, agent);
  const takesOver = takeOverOffered() && supports.take_over === true;
  const inTerminal = takesOver && openInTerminal(session?.open === true, commands.data ?? [], new Date());

  return (
    <section className="remote-dock" aria-label={remoteCopy.composer.label}>
      {pending.length > 0 ? (
        <div className="remote-prompts" role="list" aria-label={remoteCopy.prompt.list}>
          {pending.map((prompt) => (
            <PromptCard key={prompt.id} prompt={prompt} sessionId={sessionId} agent={agent} />
          ))}
        </div>
      ) : null}
      {shown.length > 0 ? (
        <ul className="remote-commands" aria-label={remoteCopy.command.list}>
          {shown.map((command) => (
            <CommandRow key={command.id} command={command} sessionId={sessionId} waiting={waiting} takesOver={takesOver} />
          ))}
        </ul>
      ) : null}
      <ContinueButton commands={commands.data ?? []} sessionId={sessionId} />
      {live.active && live.items.length > 0 ? <LivePanel items={live.items} /> : null}
      {composer ? (
        <Composer
          sessionId={sessionId}
          session={session}
          machine={composer}
          modes={status.data.permission_modes}
          defaultMode={status.data.default_permission_mode}
          queueHours={status.data.queue_hours.default}
          images={newer && supports.images}
          sendNow={(newer && turnRunning && supports.send_now) || inTerminal}
          takesOver={takesOver}
          inTerminal={inTerminal}
          shellTaken={supports.shell}
          notes={agentNotes(agent, supports)}
          picks={agentPicks(composer, agent)}
          latest={latestPick(commands.data ?? [])}
          compactTaken={supports.compact === true}
          agent={agent}
        />
      ) : null}
    </section>
  );
}

function LivePanel({ items }: { items: ActivityItem[] }) {
  const copy = remoteCopy.live;
  const view = liveView(items);
  return (
    <section className="remote-live" aria-label={copy.label} aria-live="polite">
      <header className="remote-live__head t-caption">
        <StatusGlyph work="working" decorative />
        {copy.title}
      </header>
      {view.tools.length > 0 ? (
        <ul className="remote-live__tools">
          {view.tools.map((item) => (
            <li key={item.seq} className="remote-live__tool t-footnote t-mono" data-hub-content>
              <Icon name="terminal" size={12} />
              <span>{item.text}</span>
            </li>
          ))}
        </ul>
      ) : null}
      {view.text ? (
        <p className="remote-live__text t-body" data-hub-content>
          {view.text}
        </p>
      ) : null}
      {view.ended ? <p className="remote-live__ended t-footnote t-secondary">{view.ended}</p> : null}
    </section>
  );
}

function CommandRow({
  command,
  sessionId,
  waiting,
  takesOver,
}: {
  command: RemoteCommand;
  sessionId: string;
  waiting: readonly RemoteCommand[];
  takesOver: boolean;
}) {
  const toast = useToast();
  const queryClient = useQueryClient();
  const optimistic = useOptimistic();
  const now = useNow(60_000);
  const at = parseInstant(command.finished_at ?? command.started_at ?? command.created_at);
  const shell = command.kind === 'shell';
  const lines = command.text?.split('\n') ?? [];
  const text = lines[0]?.trim();

  /**
   * Any paired app may cancel, without a passkey (hub-api §8.4): shown at once (a queued message
   * canceled, a running one stopping), and queued offline since a second cancel answers the same.
   */
  const cancel = async () => {
    const key = [...COMMANDS_KEY, sessionId];
    const put = (list: RemoteCommand[], next: RemoteCommand) => list.map((c) => (c.id === next.id ? next : c));
    const idempotencyKey = newIdempotencyKey();
    const result = await optimistic(
      (shell && text ? `! ${text}` : text) || remoteCopy.command.cancel,
      {
        key,
        apply: (list: RemoteCommand[]) =>
          put(list, command.state === 'queued' ? { ...command, state: 'canceled' } : { ...command, stop_requested: true }),
        send: () => cancelCommand(hub, command.id, idempotencyKey),
        queue: { request: cancelCommandRequest(command.id, idempotencyKey) },
        settle: (list, answer) => put(list, answer),
        rollback: (list) => put(list, command),
      },
      { reason: remoteErrorText },
    );
    if (result.ok && !result.queued) toast.show({ text: shell ? remoteCopy.shell.canceledToast : remoteCopy.command.canceledToast });
    if (!result.ok || !result.queued) void queryClient.invalidateQueries({ queryKey: key });
  };

  return (
    <li className={`remote-command remote-command--${shell ? 'shell' : command.state === 'failed' ? 'failed' : 'line'}`}>
      <StatusGlyph work={commandWorkStatus(command.state)} decorative />
      <span className="remote-command__text">
        <span className="remote-command__state t-subheadline">
          {command.kind === 'start' ? `${remoteCopy.command.started} · ` : ''}
          {commandStateText(command)}
          {at ? <span className="t-secondary"> · {agoAge(at, now)}</span> : null}
          {command.attachments.length > 0 ? (
            <span className="t-secondary"> · {remoteCopy.composer.images(command.attachments.length)}</span>
          ) : null}
          {!shell && pickedLine(command) ? <span className="t-secondary"> · {pickedLine(command)}</span> : null}
          {shell && command.timeout_seconds ? (
            <span className="t-secondary"> · {remoteCopy.shell.limitShort(limitLabel(command.timeout_seconds))}</span>
          ) : null}
        </span>
        {shell ? (
          <span className="remote-command__message remote-command__shell t-footnote t-mono" title={command.text ?? undefined}>
            <span aria-hidden="true">!</span>{' '}
            {text ? (
              <span data-hub-content>
                {text}
                {lines.length > 1 ? ' …' : ''}
              </span>
            ) : (
              <span className="t-secondary">{remoteCopy.shell.shellCommand}</span>
            )}
          </span>
        ) : text ? (
          <span className="remote-command__message t-footnote t-secondary" data-hub-content>
            {text}
          </span>
        ) : null}
        {command.detail && (shell || command.state === 'failed' || command.state === 'running') ? (
          <span className="remote-command__detail t-footnote t-secondary" data-hub-content>
            {command.detail}
          </span>
        ) : null}
        <QueueActions command={command} waiting={waiting} sessionId={sessionId} takesOver={takesOver} />
      </span>
      {isActive(command) && !command.stop_requested ? (
        <button type="button" className="button button--plain remote-command__cancel" onClick={() => void cancel()}>
          {remoteCopy.command.cancel}
        </button>
      ) : null}
    </li>
  );
}

function Composer({
  sessionId,
  session,
  machine,
  modes,
  defaultMode,
  queueHours,
  images: takesImages,
  sendNow,
  takesOver,
  inTerminal,
  shellTaken,
  notes,
  picks,
  latest,
  compactTaken,
  agent,
}: {
  sessionId: string;
  session: SessionSummary | undefined;
  /** The session's coding agent: what its `@` mentions and its `/` or `$` commands look like. */
  agent: string;
  machine: RemoteMachine;
  modes: string[];
  /** The server's default mode ("auto" since the agent's auto mode), when it names one. */
  defaultMode: string | null;
  queueHours: number;
  /** The hub and the computer's runner take images (and "send now"). */
  images: boolean;
  /** Offer "Send now": a turn of this session runs, on a hub and runner that take it, or it is open in a terminal. */
  sendNow: boolean;
  /** The runner can close the session in a terminal, which the user agrees to first. */
  takesOver: boolean;
  /** The session is open in a terminal now. */
  inTerminal: boolean;
  /** The session's agent takes `!` commands (Claude Code only today). */
  shellTaken: boolean;
  /** What the session's agent cannot do from here, said once above the field. */
  notes: string[];
  /** The models and efforts the session's agent takes on this computer; none offered when empty. */
  picks: { models: string[]; efforts: string[]; modes: AgentMode[] };
  /** What the session's last message ran with: where the pickers start. */
  latest: { model: string; effort: string; agentMode: string };
  /** The agent takes `/compact`. */
  compactTaken: boolean;
}) {
  const copy = remoteCopy.composer;
  const pickCopy = remoteCopy.pick;
  const shellCopy = remoteCopy.shell;
  const toast = useToast();
  const queryClient = useQueryClient();
  const modeId = useId();
  const timeoutId = useId();
  const fileInput = useRef<HTMLInputElement>(null);
  const input = useRef<HTMLTextAreaElement>(null);
  const [text, setText] = useState('');
  // Paths the Files view marked "Mention in message" join what is typed (docs/hub-api.md §8.21).
  useEffect(() => {
    const take = () => {
      const paths = takeMentions(sessionId);
      if (paths.length > 0) setText((current) => withMentions(current, paths));
    };
    take();
    return onMention(take);
  }, [sessionId]);
  // A rewound message comes back into the box, before what was already typed (§8.25).
  useEffect(() => {
    const take = () => {
      const draft = takeDraft(sessionId);
      if (draft !== null) setText((current) => withDraft(current, draft));
    };
    take();
    return onDraft(take);
  }, [sessionId]);
  const [mode, setMode] = useState(startingMode(modes, defaultMode));
  // Null: not touched, the session keeps what its last message used. A pick applies from the next message.
  const [pickedModel, setPickedModel] = useState<string | null>(null);
  const [pickedEffort, setPickedEffort] = useState<string | null>(null);
  const model = pickedModel ?? latest.model;
  const effort = pickedEffort ?? latest.effort;
  const [agentPick, setAgentPick] = useState<AgentModePick>({ kind: 'none' });
  // Only the agent's modes that go with the permission mode picked, as the hub checks them.
  const agentModes = modesFor(picks.modes, mode);
  // The last message's mode is where the picker starts, except one that approves everything by itself:
  // that is chosen and confirmed again for each message, never remembered.
  const remembered = skipsEverything(picks.modes, latest.agentMode) ? '' : latest.agentMode;
  // What the picker shows: the pick, else the mode the last message kept. Showing it sends nothing.
  const shownId = agentPick.kind === 'mode' ? agentPick.id : agentPick.kind === 'standard' ? '' : remembered;
  const agentMode = agentModes.some((item) => item.id === shownId) ? shownId : '';
  const skipping = skipsEverything(picks.modes, agentMode);
  // The confirmation is a value bound to this message (session, text, images, permission mode, mode), never a
  // flag: it stops counting as soon as any of them changes, and is dropped with the send and a change of session.
  const [approval, setApproval] = useState<SkipApproval | null>(null);
  const [images, setImages] = useState<PickedImage[]>([]);
  const messageNow = {
    session: sessionId,
    text: text.trim(),
    attachments: images.map((image) => `${image.name}:${image.data.length}`),
    permission: mode,
  };
  const skipBound: SkipApproval = { ...messageNow, mode: agentMode };
  const skipOk = skipping && sameApproval(approval, skipBound);
  useEffect(() => {
    setApproval(null);
    setAgentPick({ kind: 'none' });
  }, [sessionId]);
  const agentModeId = useId();
  const modelId = useId();
  const effortId = useId();
  const percent = contextPercent(session?.usage?.context);
  const [key, setKey] = useState(newIdempotencyKey);
  const [sending, setSending] = useState(false);
  const [sentBy, setSentBy] = useState<'send' | 'now' | 'compact' | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [marking, setMarking] = useState<number | null>(null);
  const [shell, setShell] = useState(false);
  const [limit, setLimit] = useState<number>(DEFAULT_SHELL_TIMEOUT);
  const [shellKey, setShellKey] = useState(newIdempotencyKey);
  const [confirming, setConfirming] = useState(false);
  const agreed = takeOverAgreed.use();
  const [closing, setClosing] = useState<'turn_end' | 'now' | null>(null);
  const [quick, setQuick] = useState<string | null>(null);
  const [shellHint, setShellHint] = useState(false);
  const [terminalOpen, setTerminalOpen] = useState(false);
  const [terminalHint, setTerminalHint] = useState(false);
  const [gitOpen, setGitOpen] = useState(false);
  const history = promptHistory.use()[sessionId] ?? [];
  const [recall, setRecall] = useState<Recall | null>(null);
  const [historyOpen, setHistoryOpen] = useState(false);
  const dictation = useDictation(
    (spoken) => setText((current) => withSpoken(current, spoken)),
    (found) => setProblem(found === 'denied' ? copy.dictateDenied : copy.dictateFailed),
  );
  const blocker = sendBlocker(machine);
  // The field grows with what is typed, up to the height its style allows.
  useEffect(() => {
    const field = input.current;
    if (!field) return;
    field.style.height = 'auto';
    if (field.scrollHeight > 0) field.style.height = `${field.scrollHeight}px`;
  }, [text]);
  // The "!" mode exists only on a hub with `sessions_shell`, for a computer that takes work now.
  const shellShown = shellOffered() && shellTaken && !blocker;
  const shellOff = shellShown ? shellBlocker(machine) : null;
  const inShell = shell && shellShown && !shellOff;
  const hint = shellOff && (shellHint || text.startsWith('!')) ? shellOff : null;
  const aids = useAidsMenu({
    sessionId,
    agent,
    enabled: !inShell && !blocker,
    text,
    field: input,
    apply: (value, at) => {
      setRecall(null);
      setText(value);
      requestAnimationFrame(() => input.current?.setSelectionRange(at, at));
    },
  });

  // A terminal exists only on a hub with `sessions_terminal`, for a computer that takes work now.
  const terminalShown = terminalOffered() && !blocker;
  const terminalOff = terminalShown ? terminalBlocker(machine) : null;

  const enterShell = (on: boolean) => {
    setShell(on);
    setProblem(null);
    setShellKey(newIdempotencyKey());
    input.current?.focus();
  };

  const onToggleShell = () => {
    if (shellOff) {
      setShellHint(true);
      return;
    }
    enterShell(!inShell);
  };

  const onChange = (value: string) => {
    if (!inShell && shellShown && !shellOff && entersShell(text, value)) {
      setText(value.slice(1));
      enterShell(true);
      return;
    }
    // A command edited after a failed send is a new command: a new key, so the hub never answers with the old one.
    if (inShell) setShellKey(newIdempotencyKey());
    setRecall(null);
    setText(value);
    aids.track();
  };

  const finishMarking = (index: number, flattened: Flattened | null, marks: Mark[]) => {
    setImages((current) =>
      current.map((image, i) => {
        if (i !== index) return image;
        const original = image.original ?? { media_type: image.media_type, data: image.data };
        if (!flattened) return { name: image.name, ...original };
        return { name: image.name, ...flattened, original, marks };
      }),
    );
    setMarking(null);
  };

  const addImages = async (files: readonly File[]) => {
    const picked: PickedImage[] = [];
    let refusal: string | null = null;
    for (const file of files) {
      if (images.length + picked.length >= MAX_IMAGES) {
        refusal = copy.tooMany;
        break;
      }
      const bytes = new Uint8Array(await file.arrayBuffer());
      const wrong = imageProblem(file.name, file.type, bytes);
      if (wrong) {
        refusal = wrong;
        continue;
      }
      picked.push({ name: file.name, media_type: sniffImage(bytes)!, data: base64Of(bytes) });
    }
    setProblem(refusal);
    if (picked.length > 0) setImages((current) => [...current, ...picked].slice(0, MAX_IMAGES));
    // Lets the same file be picked again after it was removed.
    if (fileInput.current) fileInput.current.value = '';
  };

  const onPaste = (event: ClipboardEvent<HTMLTextAreaElement>) => {
    if (!takesImages) return;
    const files = [...event.clipboardData.files].filter((file) => file.type.startsWith('image/'));
    if (files.length === 0) return;
    event.preventDefault();
    void addImages(files);
  };

  const send = async (now = false, confirmed = false) => {
    const typed = text.trim();
    if (!typed || sending || blocker) return;
    const decision = decideAgentMode(agentModes, agentPick, approval, messageNow);
    if (decision.action === 'choose-again') {
      setProblem(pickCopy.modeGone);
      return;
    }
    if (decision.action === 'confirm') {
      setProblem(pickCopy.skipConfirm);
      return;
    }
    if (inTerminal && !confirmed && (now || !agreed)) {
      setClosing(now ? 'now' : 'turn_end');
      return;
    }
    const message = takesImages ? withNotes(typed, notesText(images.map((image) => image.marks ?? []))) : typed;
    if (message.length > MAX_MESSAGE_CHARS) {
      setProblem(copy.tooLong);
      return;
    }
    setSentBy(now ? 'now' : 'send');
    setSending(true);
    setProblem(null);
    const attachments: ImageUpload[] = takesImages
      ? images.map((image) => ({ type: 'image', media_type: image.media_type, data: image.data }))
      : [];
    try {
      await trusted(() =>
        sendToSession(
          hub,
          {
            session_id: sessionId,
            text: message,
            permission_mode: mode,
            ...(attachments.length > 0 ? { attachments } : {}),
            ...(now ? { now: true } : {}),
            ...(pickedModel !== null ? { model: pickedModel || null } : {}),
            ...(pickedEffort !== null ? { effort: pickedEffort || null } : {}),
            // Nothing picked sends nothing about the mode (the session keeps its own); only an actual pick of
            // the default sends the null.
            ...(decision.agent_mode !== undefined ? { agent_mode: decision.agent_mode } : {}),
            ...(decision.confirm ? { confirm_skip_all: true } : {}),
            ...(queueOffered() ? { pausable: true } : {}),
            ...(takesOver && (confirmed || agreed) ? { take_over: true } : {}),
          },
          key,
        ),
      );
      rememberPrompt(sessionId, typed);
      dictation.stop();
      setRecall(null);
      setText('');
      setImages([]);
      // The confirmation was for this message alone, and nothing keeps a mode that approves everything.
      setApproval(null);
      if (decision.confirm) setAgentPick({ kind: 'none' });
      setKey(newIdempotencyKey());
      toast.show({ text: copy.sent(machine.machine) });
      void queryClient.invalidateQueries({ queryKey: [...COMMANDS_KEY, sessionId] });
      void queryClient.invalidateQueries({ queryKey: ['sessions', 'list'] });
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setSending(false);
    }
  };

  /** "Compact": the agent's own `/compact`, sent like any message. */
  const compact = async () => {
    if (sending || blocker) return;
    setSentBy('compact');
    setSending(true);
    setProblem(null);
    try {
      await trusted(() =>
        sendToSession(hub, { session_id: sessionId, text: '/compact', permission_mode: mode }, newIdempotencyKey()),
      );
      toast.show({ text: copy.sent(machine.machine) });
      void queryClient.invalidateQueries({ queryKey: [...COMMANDS_KEY, sessionId] });
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setSending(false);
    }
  };

  const command = text.trim();
  const toConfirm = quick ?? command;
  const canSubmit = inShell && Boolean(command) && Boolean(session) && !sending;
  const canRun = inShell && Boolean(toConfirm) && Boolean(session) && !sending;
  const quickOn = quickCommandsOffered() && inShell && Boolean(session?.repo);

  /** A saved command goes through the same confirmation as a typed one; the typed text stays. */
  const pickQuick = (picked: string) => {
    setProblem(null);
    setShellKey(newIdempotencyKey());
    setQuick(picked);
    setConfirming(true);
  };

  const closeConfirmation = () => {
    setConfirming(false);
    setQuick(null);
  };

  /** Only after the confirmation that showed the command whole; never queued offline. */
  const runShell = async () => {
    const toRun = toConfirm;
    const saved = quick !== null;
    closeConfirmation();
    if (!canRun) return;
    setSending(true);
    setProblem(null);
    try {
      await trusted(() =>
        sendShell(hub, { session_id: sessionId, command: toRun, timeout_seconds: limit, confirmed: true }, shellKey),
      );
      if (!saved) {
        setText('');
        setShell(false);
      }
      setShellKey(newIdempotencyKey());
      toast.show({ text: shellCopy.sent(machine.machine) });
      void queryClient.invalidateQueries({ queryKey: [...COMMANDS_KEY, sessionId] });
    } catch (error) {
      setProblem(remoteErrorText(error));
      if (serverCode(error) === 'shell_off') void queryClient.invalidateQueries({ queryKey: STATUS_KEY });
    } finally {
      setSending(false);
    }
  };

  const submit = () => {
    if (inShell) {
      if (canSubmit) {
        setQuick(null);
        setConfirming(true);
      }
    } else {
      void send();
    }
  };

  const onQuote = (selected: string) => {
    if (blocker || inShell) return;
    setRecall(null);
    setText((current) => withQuote(current, selected));
    toast.show({ text: copy.quoted });
    input.current?.focus();
  };

  const pickHistory = (prompt: string) => {
    setHistoryOpen(false);
    setRecall(null);
    setText(prompt);
    input.current?.focus();
  };

  /** A saved prompt goes into the box at the caret and the box keeps the focus: nothing is sent. */
  const insertPrompt = (prompt: string) => {
    const next = withPrompt(text, input.current?.selectionStart ?? text.length, prompt);
    setRecall(null);
    setText(next.text);
    toast.show({ text: aidsCopy.saved.inserted });
    input.current?.focus();
    requestAnimationFrame(() => input.current?.setSelectionRange(next.caret, next.caret));
  };

  const onKey = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (aids.onKey(event)) return;
    if (
      !inShell &&
      (event.key === 'ArrowUp' || event.key === 'ArrowDown') &&
      !event.shiftKey &&
      !event.altKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !event.nativeEvent.isComposing
    ) {
      const field = event.currentTarget;
      const step = stepRecall(history, recall, event.key, text, { start: field.selectionStart, end: field.selectionEnd });
      if (step) {
        event.preventDefault();
        setText(step.text);
        setRecall(step.recall);
        // The caret goes to the start going back and to the end coming forward, so the key can be pressed again.
        const at = event.key === 'ArrowUp' ? 0 : step.text.length;
        requestAnimationFrame(() => field.setSelectionRange(at, at));
        return;
      }
    }
    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
      event.preventDefault();
      submit();
    } else if (inShell && event.key === 'Backspace' && text === '') {
      event.preventDefault();
      enterShell(false);
    }
  };

  return (
    <div className={`remote-composer${inShell ? ' remote-composer--shell' : ''}`}>
      {closing ? (
        <TakeOverDialog
          machine={machine.machine}
          now={closing === 'now'}
          onCancel={() => setClosing(null)}
          onConfirm={() => {
            if (closing === 'turn_end') takeOverAgreed.set(true);
            setClosing(null);
            void send(closing === 'now', true);
          }}
        />
      ) : null}
      {blocker ? (
        <p className="remote-composer__note t-footnote" role="status">
          <Icon name="warning" size={12} />
          {blocker}{' '}
          <Link to={paths.sessionsSettings()}>{copy.settings}</Link>
        </p>
      ) : !machine.online ? (
        <p className="remote-composer__note t-footnote t-secondary">
          {inShell ? shellCopy.away(machine.machine) : copy.away(machine.machine, queueHours)}
        </p>
      ) : null}
      {notes.map((note) => (
        <p key={note} className="remote-composer__note t-footnote t-secondary">
          {note}
        </p>
      ))}
      {inShell ? (
        <p className="remote-composer__note remote-composer__shell-line t-footnote">
          <Icon name="terminal" size={12} />
          <span>{shellCopy.modeLine(machineName(machine))}</span>
          <button type="button" className="button button--plain" onClick={() => enterShell(false)}>
            {shellCopy.back}
          </button>
        </p>
      ) : null}
      {!inShell && images.length > 0 ? (
        <ul className="remote-images" aria-label={copy.attach}>
          {images.map((image, index) => (
            <li key={`${image.name}-${index}`} className="remote-image">
              <img src={`data:${image.media_type};base64,${image.data}`} alt={image.name} />
              <button
                type="button"
                className="remote-image__mark"
                aria-label={copy.annotate(image.name)}
                title={copy.annotate(image.name)}
                aria-pressed={Boolean(image.marks?.length)}
                onClick={() => setMarking(index)}
              >
                <Icon name="pencil" size={10} />
              </button>
              <button
                type="button"
                className="remote-image__remove"
                aria-label={copy.removeImage(image.name)}
                title={copy.removeImage(image.name)}
                onClick={() => setImages((current) => current.filter((_, i) => i !== index))}
              >
                <Icon name="close" size={10} />
              </button>
            </li>
          ))}
        </ul>
      ) : null}
      {marking !== null && images[marking] ? (
        <MarkupEditor
          image={{ name: images[marking].name, ...(images[marking].original ?? images[marking]) }}
          initial={images[marking].marks ?? []}
          onCancel={() => setMarking(null)}
          onDone={(flattened, marks) => finishMarking(marking, flattened, marks)}
        />
      ) : null}
      {quickOn && session?.repo ? (
        <QuickCommandBar repo={session.repo} current={text} disabled={sending || Boolean(blocker)} onPick={pickQuick} />
      ) : null}
      {!inShell && !blocker ? <QuoteButton onQuote={onQuote} /> : null}
      <div className="remote-composer__box">
        {aids.menu}
        <textarea
          ref={input}
          data-shortcut="composer"
          className={`remote-composer__input${inShell ? ' t-mono' : ''}`}
          rows={1}
          value={text}
          onChange={(event) => onChange(event.target.value)}
          onKeyDown={onKey}
          onSelect={aids.track}
          onFocus={aids.onFocus}
          onBlur={aids.onBlur}
          {...aids.field}
          onPaste={inShell ? undefined : onPaste}
          placeholder={inShell ? shellCopy.placeholder(machine.machine) : copy.placeholder(machine.machine)}
          aria-label={inShell ? shellCopy.label : copy.label}
          disabled={Boolean(blocker)}
          maxLength={inShell ? MAX_SHELL_COMMAND : 20000}
          spellCheck={inShell ? false : undefined}
          autoCapitalize={inShell ? 'off' : undefined}
          autoCorrect={inShell ? 'off' : undefined}
        />
      <div className="remote-composer__row">
        {shellShown ? (
          <button
            type="button"
            className={`button button--plain remote-composer__bang t-mono${inShell ? ' is-on' : ''}`}
            aria-label={shellCopy.toggle}
            aria-pressed={inShell}
            aria-disabled={shellOff ? true : undefined}
            title={shellOff ?? shellCopy.toggleHelp}
            onClick={onToggleShell}
          >
            !
          </button>
        ) : null}
        {terminalShown ? (
          <button
            type="button"
            className="button button--plain remote-composer__terminal"
            aria-disabled={terminalOff ? true : undefined}
            title={terminalOff ?? terminalCopy.openHelp}
            onClick={() => (terminalOff ? setTerminalHint(true) : setTerminalOpen(true))}
          >
            {terminalCopy.open}
          </button>
        ) : null}
        {offersSessionGit() && !blocker ? (
          <button type="button" className="button button--plain remote-composer__terminal" title={gitCopy.openHelp} onClick={() => setGitOpen(true)}>
            {gitCopy.open}
          </button>
        ) : null}
        {takesImages && !inShell ? (
          <>
            <input
              ref={fileInput}
              type="file"
              accept={IMAGE_TYPES.join(',')}
              multiple
              hidden
              data-testid="remote-image-input"
              onChange={(event) => void addImages([...(event.target.files ?? [])])}
            />
            <button
              type="button"
              className="button button--plain remote-composer__attach"
              aria-label={copy.attach}
              title={copy.attach}
              disabled={Boolean(blocker) || images.length >= MAX_IMAGES}
              onClick={() => fileInput.current?.click()}
            >
              <Icon name="paperclip" size={16} />
            </button>
          </>
        ) : null}
        {!inShell ? (
          <div className="remote-history">
            <button
              type="button"
              className="button button--plain"
              aria-label={copy.history}
              aria-expanded={historyOpen}
              title={copy.historyHelp}
              disabled={Boolean(blocker)}
              onClick={() => setHistoryOpen((open) => !open)}
            >
              <Icon name="history" size={16} />
            </button>
            {historyOpen ? (
              <ul className="remote-history__list" aria-label={copy.history}>
                {history.length === 0 ? (
                  <li className="t-footnote t-secondary">{copy.historyEmpty}</li>
                ) : (
                  history.map((prompt) => (
                    <li key={prompt}>
                      <button type="button" className="button button--plain remote-history__item" title={prompt} onClick={() => pickHistory(prompt)}>
                        {prompt.replace(/\s+/g, ' ')}
                      </button>
                    </li>
                  ))
                )}
              </ul>
            ) : null}
          </div>
        ) : null}
        {!inShell ? (
          <SavedPromptsMenu repo={session?.repo ?? null} current={text} disabled={Boolean(blocker)} onInsert={insertPrompt} />
        ) : null}
        {!inShell && dictation.supported ? (
          <button
            type="button"
            className={`button button--plain remote-composer__dictate${dictation.listening ? ' is-on' : ''}`}
            aria-label={dictation.listening ? copy.dictateStop : copy.dictate}
            aria-pressed={dictation.listening}
            title={copy.dictateHelp}
            disabled={Boolean(blocker)}
            onClick={dictation.listening ? dictation.stop : dictation.start}
          >
            <Icon name="mic" size={16} />
          </button>
        ) : null}
        <div className="remote-composer__actions">
          {inShell ? (
            <>
              <label className="visually-hidden" htmlFor={timeoutId}>
                {shellCopy.timeout}
              </label>
              <select
                id={timeoutId}
                className="assistant__select remote-composer__mode"
                value={limit}
                onChange={(event) => {
                  setLimit(Number(event.target.value));
                  setShellKey(newIdempotencyKey());
                }}
                title={shellCopy.timeout}
              >
                {SHELL_TIMEOUTS.map((seconds) => (
                  <option key={seconds} value={seconds}>
                    {limitLabel(seconds)}
                  </option>
                ))}
              </select>
            </>
          ) : (
            <>
              <label className="visually-hidden" htmlFor={modeId}>
                {remoteCopy.mode.label}
              </label>
              <select
                id={modeId}
                className="assistant__select remote-composer__mode"
                value={mode}
                onChange={(event) => setMode(event.target.value)}
                disabled={Boolean(blocker)}
                title={remoteCopy.mode.label}
              >
                {modes.map((value) => (
                  <option key={value} value={value}>
                    {modeLabel(value)}
                  </option>
                ))}
              </select>
              {picks.models.length > 0 ? (
                <>
                  <label className="visually-hidden" htmlFor={modelId}>
                    {pickCopy.model}
                  </label>
                  <select
                    id={modelId}
                    className="assistant__select remote-composer__mode"
                    value={model}
                    onChange={(event) => setPickedModel(event.target.value)}
                    disabled={Boolean(blocker)}
                    title={`${pickCopy.model}. ${pickCopy.applies}`}
                  >
                    <option value="">{pickCopy.defaultModel}</option>
                    {[...new Set([...picks.models, ...(model ? [model] : [])])].map((value) => (
                      <option key={value} value={value}>
                        {value}
                      </option>
                    ))}
                  </select>
                </>
              ) : null}
              {picks.efforts.length > 0 ? (
                <>
                  <label className="visually-hidden" htmlFor={effortId}>
                    {pickCopy.effort}
                  </label>
                  <select
                    id={effortId}
                    className="assistant__select remote-composer__mode"
                    value={effort}
                    onChange={(event) => setPickedEffort(event.target.value)}
                    disabled={Boolean(blocker)}
                    title={`${pickCopy.effort}. ${pickCopy.applies}`}
                  >
                    <option value="">{pickCopy.defaultEffort}</option>
                    {picks.efforts.map((value) => (
                      <option key={value} value={value}>
                        {pickCopy.efforts[value] ?? value}
                      </option>
                    ))}
                  </select>
                </>
              ) : null}
              {agentModes.length > 0 ? (
                <>
                  <label className="visually-hidden" htmlFor={agentModeId}>
                    {pickCopy.mode}
                  </label>
                  <select
                    id={agentModeId}
                    className="assistant__select remote-composer__mode"
                    value={agentMode}
                    onChange={(event) => {
                      setAgentPick(event.target.value ? { kind: 'mode', id: event.target.value } : { kind: 'standard' });
                      setApproval(null);
                    }}
                    disabled={Boolean(blocker)}
                    title={`${pickCopy.mode}. ${pickCopy.applies}`}
                  >
                    <option value="">{pickCopy.defaultMode}</option>
                    {agentModes.map((item) => (
                      <option key={item.id} value={item.id}>
                        {item.kind === 'skip' ? `${item.name} (${pickCopy.skipTag})` : item.name}
                      </option>
                    ))}
                  </select>
                </>
              ) : null}
              {skipping ? (
                <label className="remote-composer__confirm">
                  <input type="checkbox" checked={skipOk} onChange={(event) => setApproval(event.target.checked ? skipBound : null)} />
                  <span>{pickCopy.skipConfirm}</span>
                </label>
              ) : null}
              {percent !== null ? (
                <span
                  className={`remote-gauge${percent >= CONTEXT_WARN ? ' remote-gauge--warn' : ''}`}
                  role="img"
                  aria-label={percent >= CONTEXT_WARN ? `${pickCopy.gauge(percent)}. ${pickCopy.near}` : pickCopy.gauge(percent)}
                  title={pickCopy.gauge(percent)}
                >
                  <span className="remote-gauge__fill" style={{ width: `${percent}%` }} />
                </span>
              ) : null}
              {compactTaken && percent !== null && percent >= CONTEXT_WARN ? (
                <PendingButton
                  className="button--plain remote-composer__compact"
                  onClick={() => void compact()}
                  pending={sending && sentBy === 'compact'}
                  expecting="seconds"
                  disabled={Boolean(blocker) || (sending && sentBy !== 'compact')}
                  title={pickCopy.compactHelp}
                >
                  {pickCopy.compact}
                </PendingButton>
              ) : null}
            </>
          )}
          <span className="remote-composer__send">
            {sendNow && !inShell ? (
              <button
                type="button"
                className="button button--icon remote-composer__now"
                data-shortcut="send-now"
                onClick={() => void send(true)}
                disabled={Boolean(blocker) || sending || !text.trim()}
                aria-label={copy.sendNow}
                title={copy.sendNowHelp}
                aria-busy={(sending && sentBy === 'now') || undefined}
              >
                {sending && sentBy === 'now' ? <span className="pending-button__spinner" aria-hidden="true" /> : <Glyph name="bolt" size={15} />}
              </button>
            ) : null}
            {inShell ? (
              <button
                type="button"
                className="button button--primary remote-composer__go"
                onClick={submit}
                disabled={!canSubmit}
                aria-label={sending ? shellCopy.sending : shellCopy.run}
                title={`${shellCopy.run} (${modLabel('Enter')})`}
                aria-busy={sending || undefined}
              >
                {sending ? <span className="pending-button__spinner" aria-hidden="true" /> : <Icon name="terminal" size={15} />}
              </button>
            ) : (
              <button
                type="button"
                className="button button--primary remote-composer__go"
                onClick={() => void send()}
                disabled={Boolean(blocker) || sending || !text.trim()}
                aria-label={sending ? copy.sending : copy.send}
                title={`${copy.send} (${modLabel('Enter')})`}
                aria-busy={(sending && sentBy === 'send') || undefined}
              >
                {sending && sentBy === 'send' ? <span className="pending-button__spinner" aria-hidden="true" /> : <Icon name="arrowUp" size={20} />}
              </button>
            )}
          </span>
        </div>
      </div>
      </div>
      {hint ? (
        <p className="remote-composer__note t-footnote t-secondary" role="status">
          <Icon name="terminal" size={12} />
          {hint}
        </p>
      ) : null}
      {terminalHint && terminalOff ? (
        <p className="remote-composer__note t-footnote t-secondary" role="status">
          <Icon name="terminal" size={12} />
          {terminalOff}
        </p>
      ) : null}
      {problem ? (
        <p className="field__error" role="alert">
          {problem}
        </p>
      ) : null}
      {terminalOpen ? (
        <TerminalDialog sessionId={sessionId} machine={machineName(machine)} onClose={() => setTerminalOpen(false)} />
      ) : null}
      {gitOpen ? <GitDialog sessionId={sessionId} machine={machineName(machine)} onClose={() => setGitOpen(false)} /> : null}
      {confirming && session ? (
        <ShellConfirmDialog
          command={toConfirm}
          machine={machineName(machine)}
          folder={placeOf(session)}
          branch={session.branch}
          limit={limitLabel(limit)}
          onRun={() => void runShell()}
          onCancel={() => {
            closeConfirmation();
            input.current?.focus();
          }}
        />
      ) : null}
      <Link to={paths.sessionRights(sessionId)} className="remote-composer__rights t-footnote">
        <Icon name="lock" size={12} />
        {copy.rights}
      </Link>
    </div>
  );
}

export function PromptCard({ prompt, sessionId, agent }: { prompt: RemotePrompt; sessionId?: string; agent?: string }) {
  const copy = remoteCopy.prompt;
  const toast = useToast();
  const queryClient = useQueryClient();
  const now = useNow(30_000);
  const [picks, setPicks] = useState<Record<string, QuestionPick>>({});
  const [reason, setReason] = useState('');
  const [answering, setAnswering] = useState<'deny' | 'always' | 'answer' | 'allow' | null>(null);
  const working = answering !== null;
  const [problem, setProblem] = useState<string | null>(null);
  const questions = prompt.kind === 'question' ? (prompt.questions ?? []) : [];
  const answers = questions.length > 0 ? answersOf(questions, picks) : null;
  const left = minutesLeft(prompt, now);

  const answer = async (body: Answer, done: string) => {
    setAnswering(body.decision === 'deny' ? 'deny' : 'answers' in body ? 'answer' : 'scope' in body ? 'always' : 'allow');
    setProblem(null);
    try {
      await trusted(() => answerPrompt(hub, prompt.id, body));
      toast.show({ text: done });
      void queryClient.invalidateQueries({ queryKey: PROMPTS_KEY });
    } catch (error) {
      setProblem(remoteErrorText(error));
      const code = serverCode(error);
      if (code === 'answered' || code === 'expired' || code === 'canceled' || promptChanged(error)) {
        void queryClient.invalidateQueries({ queryKey: PROMPTS_KEY });
      }
    } finally {
      setAnswering(null);
    }
  };

  const deny = () => {
    const message = reason.trim();
    void answer({ decision: 'deny', ...(message ? { message } : {}) }, copy.denied);
  };

  const risky = prompt.risk.level === 'high';
  const denyFirst = defaultDecision(prompt) === 'deny';
  const [confirming, setConfirming] = useState(false);
  const card = useRef<HTMLElement>(null);
  useEffect(() => {
    const element = card.current;
    if (!element || questions.length > 0) return;
    const open = () => setConfirming(true);
    element.addEventListener(CONFIRM_ALLOW_EVENT, open);
    return () => element.removeEventListener(CONFIRM_ALLOW_EVENT, open);
  }, [questions.length]);
  const always = offersSessionScope(prompt);

  return (
    <article
      className={`remote-prompt${risky ? ' remote-prompt--risky' : ''}`}
      role="listitem"
      aria-label={promptTitle(prompt, agent)}
      data-session={sessionId}
      data-prompt-card
      ref={card}
    >
      <header className="remote-prompt__head">
        <Icon name="attention" size={14} />
        <span className="t-headline">{promptTitle(prompt, agent)}</span>
        {left !== null ? <span className="t-caption t-secondary">{copy.expires(left)}</span> : null}
      </header>
      {risky ? (
        <p className="remote-prompt__risk t-subheadline" role="note">
          <Icon name="warning" size={12} />
          <span data-hub-content>
            {prompt.risk.reasons.length > 0 ? copy.risky(prompt.risk.reasons.join(', ')) : copy.riskyAny}
          </span>
        </p>
      ) : null}
      {prompt.summary ? (
        <p className="remote-prompt__summary" data-hub-content>
          {prompt.summary}
        </p>
      ) : null}
      {prompt.detail ? (
        <pre className="remote-prompt__detail t-mono" data-hub-content>
          {prompt.detail}
        </pre>
      ) : null}
      {questions.map((question) => (
        <QuestionBlock
          key={question.question}
          question={question}
          pick={picks[question.question]}
          onPick={(pick) => setPicks((current) => ({ ...current, [question.question]: pick }))}
        />
      ))}
      {questions.length === 0 && !isShellPrompt(prompt) ? (
        <input
          className="field__input remote-prompt__reason"
          value={reason}
          onChange={(event) => setReason(event.target.value)}
          placeholder={copy.reason}
          aria-label={copy.reason}
          maxLength={1000}
        />
      ) : null}
      {problem ? (
        <p className="field__error" role="alert">
          {problem}
        </p>
      ) : null}
      {always ? (
        <div className="remote-prompt__rules">
          <p className="t-footnote t-secondary">{copy.alwaysRules}</p>
          <ul>
            {prompt.session_rules.map((rule) => (
              <li key={rule} className="t-footnote t-mono" data-hub-content>
                {rule}
              </li>
            ))}
          </ul>
        </div>
      ) : null}
      <div className="remote-prompt__actions">
        <PendingButton
          className={denyFirst ? 'button--primary' : undefined}
          data-shortcut={questions.length === 0 ? 'deny' : undefined}
          onClick={deny}
          pending={answering === 'deny'}
          expecting="seconds"
          disabled={working && answering !== 'deny'}
        >
          {copy.deny}
        </PendingButton>
        {always ? (
          <PendingButton
            pending={answering === 'always'}
            expecting="seconds"
            disabled={working && answering !== 'always'}
            onClick={() =>
              void answer({ decision: 'allow', scope: 'session', session_digest: prompt.session_digest! }, copy.allowedSession)
            }
          >
            {copy.always}
          </PendingButton>
        ) : null}
        {questions.length > 0 ? (
          <PendingButton
            className={denyFirst ? undefined : 'button--primary'}
            pending={answering === 'answer'}
            expecting="seconds"
            disabled={(working && answering !== 'answer') || (!working && answers === null)}
            onClick={() => answers && void answer({ decision: 'allow', answers }, copy.answered)}
          >
            {working ? copy.answering : copy.answer}
          </PendingButton>
        ) : (
          <PendingButton
            className={denyFirst ? undefined : 'button--primary'}
            data-shortcut="approve"
            pending={answering === 'allow'}
            expecting="seconds"
            disabled={working && answering !== 'allow'}
            onClick={() => void answer({ decision: 'allow' }, copy.allowed)}
          >
            {copy.allow}
          </PendingButton>
        )}
      </div>
      {confirming ? (
        <AllowConfirm
          title={promptTitle(prompt, agent)}
          riskNote={risky ? (prompt.risk.reasons.length > 0 ? copy.risky(prompt.risk.reasons.join(', ')) : copy.riskyAny) : null}
          summary={prompt.summary}
          detail={prompt.detail}
          labels={{ cancel: commonCopy.cancel, allow: copy.allow }}
          working={working}
          onCancel={() => setConfirming(false)}
          onAllow={() => {
            setConfirming(false);
            void answer({ decision: 'allow' }, copy.allowed);
          }}
        />
      ) : null}
    </article>
  );
}

function QuestionBlock({
  question,
  pick,
  onPick,
}: {
  question: NonNullable<RemotePrompt['questions']>[number];
  pick: QuestionPick | undefined;
  onPick: (pick: QuestionPick) => void;
}) {
  const copy = remoteCopy.prompt;
  const groupId = useId();
  const picked = pick?.picked ?? [];
  return (
    <div className="remote-question">
      {question.header ? <span className="remote-question__header t-caption">{question.header}</span> : null}
      <p className="t-body" id={groupId} data-hub-content>
        {question.question}
      </p>
      <p className="t-caption t-secondary">{question.multi_select ? copy.multi : copy.single}</p>
      <div className="remote-question__options" role={question.multi_select ? 'group' : 'radiogroup'} aria-labelledby={groupId}>
        {question.options.map((option) => {
          const on = picked.includes(option.label);
          return (
            <button
              key={option.label}
              type="button"
              role={question.multi_select ? 'checkbox' : 'radio'}
              aria-checked={on}
              className={`remote-option${on ? ' is-checked' : ''}`}
              onClick={() => onPick(toggled(question, pick, option.label))}
            >
              <span className="remote-option__label" data-hub-content>
                {option.label}
              </span>
              {option.description ? (
                <span className="remote-option__description t-footnote t-secondary" data-hub-content>
                  {option.description}
                </span>
              ) : null}
            </button>
          );
        })}
      </div>
      <input
        className="field__input"
        value={pick?.own ?? ''}
        onChange={(event) => onPick({ picked: event.target.value.trim() ? [] : picked, own: event.target.value })}
        placeholder={copy.ownPlaceholder}
        aria-label={copy.own}
        maxLength={1000}
      />
    </div>
  );
}
