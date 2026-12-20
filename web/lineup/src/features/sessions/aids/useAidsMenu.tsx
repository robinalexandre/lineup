/**
 * The `@` and `/` menus of the message box (docs/hub-api.md §8.26): the files and folders of the
 * session's folder, and the commands and skills of its agent. The hook decides when a menu is open,
 * reads what it lists, handles the keys (arrows, Enter, Escape) without ever clashing with sending
 * (Ctrl or Cmd Enter) or with recalling a prompt (Up at the very start of the box), and hands back
 * the text to put in the box. Nothing is sent.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useId, useMemo, useState, type KeyboardEvent, type ReactNode, type RefObject } from 'react';
import { hub } from '../../../api/hub';
import { fileTreeQuery, offersSessionFiles, type FileEntry } from '../../../api/sessionFiles';
import { serverCode } from '../../../api/sessionFeedback';
import { offersSlashMenu } from '../../../api/sessionAids';
import { AidsMenu, type MenuOption } from './AidsMenu';
import { aidsCopy } from './copy';
import {
  filterSlash,
  foldersIn,
  mentionInsert,
  replaceTrigger,
  searchPaths,
  slashInsert,
  triggerAt,
  type PathHit,
  type Trigger,
} from './model';
import { useSlashMenu } from './queries';

/** The sign an agent takes before its commands and skills; an agent without commands has none. */
export function commandSign(agent: string): '/' | '$' | null {
  if (agent === 'claude') return '/';
  if (agent === 'codex') return '$';
  return null;
}

function useDebounced<T>(value: T, ms: number): T {
  const [held, setHeld] = useState(value);
  useEffect(() => {
    const timer = window.setTimeout(() => setHeld(value), ms);
    return () => window.clearTimeout(timer);
  }, [value, ms]);
  return held;
}

function filesNotice(error: unknown): string {
  const copy = aidsCopy.files;
  switch (serverCode(error)) {
    case 'files_off':
      return copy.off;
    case 'runner_offline':
    case 'runner_timeout':
      return copy.offline;
    case 'runner_too_old':
      return copy.tooOld;
    default:
      return copy.failed;
  }
}

function commandsNotice(error: unknown): string {
  const copy = aidsCopy.commands;
  switch (serverCode(error)) {
    case 'runner_offline':
    case 'runner_timeout':
      return copy.offline;
    case 'runner_too_old':
    case 'agent_unsupported':
      return copy.tooOld;
    case 'not_allowed':
    case 'no_folder':
      return copy.notAllowed;
    default:
      return copy.failed;
  }
}

export interface AidsMenuState {
  /** The open menu, to render inside the box's wrapper; null when none is open. */
  menu: ReactNode;
  /** Attributes for the message field. */
  field: { 'aria-autocomplete'?: 'list'; 'aria-controls'?: string; 'aria-activedescendant'?: string; 'aria-describedby'?: string };
  /** Where the caret is, after a change or a move. */
  track: () => void;
  onFocus: () => void;
  onBlur: () => void;
  /** True when the key was the menu's: the field must do nothing more with it. */
  onKey: (event: KeyboardEvent<HTMLTextAreaElement>) => boolean;
}

export function useAidsMenu({
  sessionId,
  agent,
  enabled,
  text,
  field,
  apply,
}: {
  sessionId: string;
  agent: string;
  /** False in the `!` mode and while the box is locked. */
  enabled: boolean;
  text: string;
  field: RefObject<HTMLTextAreaElement | null>;
  /** The box's new text, and where its caret goes. */
  apply: (text: string, caret: number) => void;
}): AidsMenuState {
  const id = useId();
  const [caret, setCaret] = useState(0);
  const [focused, setFocused] = useState(false);
  const [active, setActive] = useState(0);
  const [dismissed, setDismissed] = useState<Pick<Trigger, 'kind' | 'start'> | null>(null);
  const [warm, setWarm] = useState(false);

  const sign = enabled ? commandSign(agent) : null;
  const filesOn = enabled && offersSessionFiles();
  const slashOn = sign !== null && offersSlashMenu();
  const found = focused ? triggerAt(text, caret, { files: filesOn, command: slashOn ? sign : null }) : null;
  const shown = found && !(dismissed && dismissed.kind === found.kind && dismissed.start === found.start) ? found : null;

  useEffect(() => {
    if (dismissed && (!found || found.kind !== dismissed.kind || found.start !== dismissed.start)) setDismissed(null);
  }, [found, dismissed]);

  // Once the files were asked for, they stay for the box's life: typing `@` again is instant.
  useEffect(() => {
    if (found?.kind === 'file') setWarm(true);
  }, [found?.kind]);

  const asking = found?.kind === 'file';
  const tree = useQuery({
    ...fileTreeQuery(hub, sessionId, ''),
    staleTime: 60_000,
    enabled: filesOn && (asking || warm),
  });
  const query = found?.kind === 'file' ? found.query : '';
  const typed = useDebounced(query.trim(), 200);
  // A listing the hub cut is searched there too, for what the first part of it left out.
  const narrowed = useQuery({
    ...fileTreeQuery(hub, sessionId, typed),
    enabled: filesOn && asking && typed !== '' && tree.data?.truncated === true,
  });
  const entries: readonly FileEntry[] = useMemo(() => {
    if (!tree.data) return [];
    if (!tree.data.truncated || !narrowed.data) return tree.data.files;
    const known = new Set(tree.data.files.map((file) => file.path));
    return [...tree.data.files, ...narrowed.data.files.filter((file) => !known.has(file.path))];
  }, [tree.data, narrowed.data]);
  const paths = useMemo(() => entries.map((file) => file.path), [entries]);
  const folders = useMemo(() => foldersIn(entries), [entries]);

  const slash = useSlashMenu(sessionId, slashOn && found?.kind === 'command');

  const kind = found?.kind;
  const typedQuery = found?.query ?? '';
  const hits: PathHit[] = useMemo(
    () => (kind === 'file' ? searchPaths(paths, folders, typedQuery).filter((hit) => mentionInsert(agent, hit) !== null) : []),
    [kind, typedQuery, paths, folders, agent],
  );

  const items = useMemo(
    () => (kind === 'command' && slash.data ? filterSlash(slash.data.items, typedQuery) : []),
    [kind, typedQuery, slash.data],
  );

  const options: MenuOption[] = useMemo(() => {
    if (kind === 'file') {
      return hits.map((hit) => ({
        id: `${hit.folder ? 'd' : 'f'}:${hit.path}`,
        primary: hit.folder ? `${hit.path}/` : hit.path,
        secondary: null,
        tag: hit.folder ? aidsCopy.files.folder : null,
        mono: true,
      }));
    }
    const token = slash.data?.token ?? sign ?? '/';
    return items.map((item) => ({
      id: `${item.scope}:${item.kind}:${item.name}`,
      primary: `${token}${item.name}`,
      secondary: item.description ?? (item.scope === 'builtin' ? (aidsCopy.commands.builtins[item.name] ?? null) : null),
      tag: aidsCopy.commands.scopes[item.scope] ?? null,
      mono: true,
    }));
  }, [kind, hits, items, slash.data?.token, sign]);

  let notice: string | null = null;
  if (found?.kind === 'file') {
    // Only a bare `@` explains what is wrong: `@alice` is probably not a file.
    if (found.query === '') {
      if (tree.isError) notice = filesNotice(tree.error);
      else if (tree.isPending) notice = aidsCopy.files.loading;
      else if (options.length === 0) notice = aidsCopy.files.empty;
      else if (tree.data?.truncated) notice = aidsCopy.files.cut;
    } else if (tree.data?.truncated && options.length > 0 && narrowed.isFetching) {
      notice = aidsCopy.files.cut;
    }
  } else if (found?.kind === 'command') {
    if (slash.isError) notice = commandsNotice(slash.error);
    else if (slash.isPending) notice = aidsCopy.commands.loading;
    else if (found.query === '' && options.length === 0) notice = aidsCopy.commands.empty;
  }

  const open = shown !== null && (options.length > 0 || notice !== null);
  const signature = `${kind ?? ''}:${typedQuery}`;
  useEffect(() => setActive(0), [signature]);
  const current = Math.min(active, Math.max(options.length - 1, 0));

  const pick = (index: number) => {
    if (!found) return;
    const option = options[index];
    if (!option) return;
    let insert: string | null = null;
    if (found.kind === 'file') {
      const hit = hits[index];
      insert = hit ? mentionInsert(agent, hit) : null;
    } else {
      const item = items[index];
      insert = item ? slashInsert(slash.data?.token ?? sign ?? '/', item) : null;
    }
    if (insert === null) return;
    const next = replaceTrigger(text, found, insert);
    setCaret(next.caret);
    apply(next.text, next.caret);
  };

  const track = () => setCaret(field.current?.selectionStart ?? 0);

  const onKey = (event: KeyboardEvent<HTMLTextAreaElement>): boolean => {
    if (!open || event.nativeEvent.isComposing || event.altKey || event.ctrlKey || event.metaKey) return false;
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      if (found) setDismissed({ kind: found.kind, start: found.start });
      return true;
    }
    if (options.length === 0 || event.shiftKey) return false;
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      const step = event.key === 'ArrowDown' ? 1 : -1;
      setActive((current + step + options.length) % options.length);
      return true;
    }
    if (event.key === 'Enter') {
      event.preventDefault();
      pick(current);
      return true;
    }
    return false;
  };

  const label =
    found?.kind === 'file' ? aidsCopy.files.label : agent === 'codex' ? aidsCopy.commands.labelCodex : aidsCopy.commands.label;
  const hint = found?.kind === 'file' ? aidsCopy.files.hint : `${aidsCopy.commands.hint} ${aidsCopy.commands.notSent}`;

  const menu = open ? (
    <AidsMenu
      id={id}
      label={label}
      options={options}
      active={current}
      notice={notice}
      hint={hint}
      announce={options.length > 0 ? `${aidsCopy.results(options.length)}. ${options[current]?.primary ?? ''}` : ''}
      onActive={setActive}
      onPick={pick}
    />
  ) : null;

  const listed = open && options.length > 0;
  return {
    menu,
    field: open
      ? {
          'aria-autocomplete': 'list',
          'aria-describedby': `${id}-hint`,
          ...(listed ? { 'aria-controls': id, 'aria-activedescendant': `${id}-${current}` } : {}),
        }
      : {},
    track,
    onFocus: () => {
      setFocused(true);
      track();
    },
    onBlur: () => setFocused(false),
    onKey,
  };
}
