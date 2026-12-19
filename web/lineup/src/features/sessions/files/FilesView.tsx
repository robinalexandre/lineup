/**
 * A session's files (docs/hub-api.md §8.21): the tree of its folder, a search by name, a file
 * opened read-only (Markdown drawn, images and PDFs previewed, code coloured, secrets masked on
 * the computer and on the hub), "Mention in message" and, from a trusted device after a
 * confirmation, adding a file or a photo to a folder of the worktree, never over an existing
 * file. Nothing is kept: every read goes to the session's computer and the view keeps no copy.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useMemo, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import {
  fileContentQuery,
  fileTreeQuery,
  UPLOAD_MAX_BYTES,
  uploadSessionFile,
  type FileContent,
  type FileEntry,
} from '../../../api/sessionFiles';
import { serverCode } from '../../../api/sessionFeedback';
import { paths } from '../../../app/links';
import { Dialog } from '../../../design/Dialog';
import { EmptyState, SkeletonRow } from '../../../design/components';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { useToast } from '../../../shared/toast';
import { Markdown } from '../Markdown';
import { sessionTitle } from '../model';
import { copyText, useSessionDetail } from '../queries';
import { sessionsCopy } from '../copy';
import { trusted } from '../remote/queries';
import { filesCopy } from './copy';
import { extensionOf, HIGHLIGHT_LINES, tokenize } from './highlight';
import { mentionPath } from './mention';
import { buildTree, foldersOf, validName, type TreeNode } from './tree';
import './files.css';

const MARKDOWN = new Set(['md', 'markdown', 'mdx']);

function errorText(error: unknown, fallback: string): string {
  const code = serverCode(error);
  const known = filesCopy.errors as Record<string, string>;
  return (code && known[code]) || fallback;
}

export function FilesView({ sessionId, file }: { sessionId: string; file: string | null }) {
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const toast = useToast();
  const session = useSessionDetail(sessionId).data?.session;
  const [search, setSearch] = useState('');
  const [typed, setTyped] = useState('');
  const [selected, setSelected] = useState<string | null>(file);
  const [open, setOpen] = useState<ReadonlySet<string>>(new Set());
  const [adding, setAdding] = useState(false);
  const searchId = useId();

  useEffect(() => {
    const timer = window.setTimeout(() => setSearch(typed.trim()), 250);
    return () => window.clearTimeout(timer);
  }, [typed]);

  const full = useQuery(fileTreeQuery(hub, sessionId, ''));
  // A tree cut at the hub's cap is searched there; a whole one is searched here.
  const remote = useQuery({ ...fileTreeQuery(hub, sessionId, search), enabled: search !== '' && full.data?.truncated === true });
  const needle = search.toLowerCase();
  const files: FileEntry[] = useMemo(() => {
    if (!full.data) return [];
    if (!needle) return full.data.files;
    if (full.data.truncated) return remote.data?.files ?? [];
    return full.data.files.filter((f) => f.path.toLowerCase().includes(needle));
  }, [full.data, remote.data, needle]);
  const tree = useMemo(() => (needle ? [] : buildTree(files)), [files, needle]);
  const folders = useMemo(() => foldersOf(full.data?.files ?? []), [full.data]);
  const searching = needle !== '' && full.data?.truncated === true && remote.isFetching;

  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: ['sessions', 'files', sessionId] });
    void queryClient.invalidateQueries({ queryKey: ['sessions', 'file', sessionId] });
  };

  const toggle = (path: string) =>
    setOpen((current) => {
      const next = new Set(current);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });

  const mention = (path: string) => {
    mentionPath(sessionId, path);
    toast.show({ text: filesCopy.mentioned(path) });
    navigate(paths.session(sessionId));
  };

  let list;
  if (full.isPending) {
    list = (
      <div aria-busy="true" aria-label={filesCopy.refreshing}>
        <SkeletonRow />
        <SkeletonRow />
        <SkeletonRow />
      </div>
    );
  } else if (full.isError) {
    list = (
      <EmptyState action={{ label: filesCopy.retry, onClick: () => void full.refetch() }}>
        {errorText(full.error, filesCopy.treeFailed)}
      </EmptyState>
    );
  } else if (needle && !searching && files.length === 0) {
    list = <p className="t-secondary">{filesCopy.noMatch(search)}</p>;
  } else if (!needle && files.length === 0) {
    list = <p className="t-secondary">{filesCopy.noFiles}</p>;
  } else if (needle) {
    list = (
      <ul className="files__flat" aria-label={filesCopy.treeLabel}>
        {files.map((entry) => (
          <li key={entry.path}>
            <button
              type="button"
              className="files__item t-mono"
              aria-current={selected === entry.path ? 'true' : undefined}
              onClick={() => setSelected(entry.path)}
            >
              {entry.path}
            </button>
          </li>
        ))}
      </ul>
    );
  } else {
    list = (
      <ul className="files__tree" aria-label={filesCopy.treeLabel}>
        {tree.map((node) => (
          <TreeItem key={node.path} node={node} depth={0} open={open} selected={selected} onToggle={toggle} onSelect={setSelected} />
        ))}
      </ul>
    );
  }

  return (
    <div className="transcript files-view">
      <div className="transcript__toolbar" role="toolbar" aria-label={filesCopy.title}>
        <Link to={paths.session(sessionId)} className="button button--plain transcript__back" aria-label={filesCopy.backLabel}>
          <Icon name="back" size={13} />
          {filesCopy.back}
        </Link>
      </div>
      <div className="transcript__scroll">
        <div className="files">
          <p className="t-kicker">{session ? sessionTitle(session) : sessionsCopy.title}</p>
          <div className="files__head">
            <h1 className="t-title2">{filesCopy.title}</h1>
            <div className="files__actions">
              <button type="button" className="button" onClick={() => setAdding(true)} disabled={!full.data}>
                <Icon name="plus" size={14} />
                {filesCopy.upload.action}
              </button>
              <PendingButton pending={full.isFetching && !full.isPending} expecting="seconds" stage={filesCopy.refreshing} stages={[filesCopy.refreshing]} onClick={refresh}>
                <Icon name="refresh" size={14} />
                {filesCopy.refresh}
              </PendingButton>
            </div>
          </div>
          {full.data ? (
            <p className="files__meta t-caption t-secondary">
              {full.data.branch ? <span className="t-mono">{filesCopy.branch(full.data.branch)}</span> : null}
              <span>{filesCopy.count(full.data.files.length)}</span>
            </p>
          ) : null}
          <div className="files__layout">
            <section className="files__side">
              <label className="files__search" htmlFor={searchId}>
                <span className="visually-hidden">{filesCopy.searchLabel}</span>
                <Icon name="search" size={14} />
                <input
                  id={searchId}
                  type="search"
                  className="field__input"
                  value={typed}
                  placeholder={filesCopy.searchPlaceholder}
                  autoComplete="off"
                  spellCheck={false}
                  onChange={(event) => setTyped(event.target.value)}
                />
              </label>
              {list}
              {full.data?.truncated ? <p className="field__help">{filesCopy.truncated}</p> : null}
            </section>
            <section className="files__main" aria-live="polite">
              {selected ? (
                <FileViewer key={selected} sessionId={sessionId} path={selected} onMention={mention} />
              ) : (
                <p className="t-secondary files__pick">{filesCopy.pick}</p>
              )}
            </section>
          </div>
        </div>
      </div>
      {adding ? (
        <UploadDialog
          sessionId={sessionId}
          folders={folders}
          onClose={() => setAdding(false)}
          onDone={(path) => {
            setAdding(false);
            toast.show({ text: filesCopy.upload.done(path) });
            setSelected(path);
            refresh();
          }}
        />
      ) : null}
    </div>
  );
}

function TreeItem({
  node,
  depth,
  open,
  selected,
  onToggle,
  onSelect,
}: {
  node: TreeNode;
  depth: number;
  open: ReadonlySet<string>;
  selected: string | null;
  onToggle: (path: string) => void;
  onSelect: (path: string) => void;
}) {
  const indent = { paddingInlineStart: `${depth * 14}px` };
  if (!node.folder) {
    return (
      <li>
        <button
          type="button"
          className="files__item t-mono"
          style={indent}
          aria-current={selected === node.path ? 'true' : undefined}
          onClick={() => onSelect(node.path)}
        >
          <Icon name="report" size={12} />
          {node.name}
        </button>
      </li>
    );
  }
  const isOpen = open.has(node.path);
  return (
    <li>
      <button
        type="button"
        className="files__item files__folder t-mono"
        style={indent}
        aria-expanded={isOpen}
        aria-label={isOpen ? filesCopy.collapse(node.path) : filesCopy.expand(node.path)}
        onClick={() => onToggle(node.path)}
      >
        <Icon name={isOpen ? 'chevronDown' : 'chevronRight'} size={12} />
        {node.name}
      </button>
      {isOpen ? (
        <ul>
          {node.children.map((child) => (
            <TreeItem key={child.path} node={child} depth={depth + 1} open={open} selected={selected} onToggle={onToggle} onSelect={onSelect} />
          ))}
        </ul>
      ) : null}
    </li>
  );
}

function FileViewer({ sessionId, path, onMention }: { sessionId: string; path: string; onMention: (path: string) => void }) {
  const toast = useToast();
  const query = useQuery(fileContentQuery(hub, sessionId, path));
  const data = query.data;
  const [source, setSource] = useState(false);
  const markdown = MARKDOWN.has(extensionOf(path));

  const copyPath = async () => {
    if (await copyText(path)) toast.show({ text: filesCopy.pathCopied });
  };

  let body;
  if (query.isPending) {
    body = (
      <p className="t-secondary" role="status">
        {filesCopy.opening}
      </p>
    );
  } else if (query.isError) {
    body = (
      <EmptyState action={{ label: filesCopy.retry, onClick: () => void query.refetch() }}>
        {errorText(query.error, filesCopy.loadFailed)}
      </EmptyState>
    );
  } else if (data) {
    body = <Content data={data} markdown={markdown && !source} />;
  }

  return (
    <article className="file-viewer">
      <header className="file-viewer__head">
        <h2 className="t-headline t-mono file-viewer__path">{path}</h2>
        <span className="t-caption t-secondary">
          {data ? `${filesCopy.size(data.size)} · ` : ''}
          {filesCopy.readOnly}
        </span>
        <div className="file-viewer__actions">
          {markdown && data?.kind === 'text' ? (
            <button type="button" className="button button--plain" aria-pressed={source} onClick={() => setSource((value) => !value)}>
              {source ? filesCopy.rendered : filesCopy.source}
            </button>
          ) : null}
          <button type="button" className="button button--plain" onClick={() => void copyPath()}>
            {filesCopy.copyPath}
          </button>
          <button type="button" className="button" onClick={() => onMention(path)}>
            <Icon name="paperplane" size={14} />
            {filesCopy.mention}
          </button>
        </div>
      </header>
      {data?.redacted ? (
        <p className="field__help" role="note">
          {filesCopy.redacted}
        </p>
      ) : null}
      {body}
      {data?.truncated ? <p className="field__help">{filesCopy.textCut}</p> : null}
    </article>
  );
}

function Content({ data, markdown }: { data: FileContent; markdown: boolean }) {
  if (data.kind === 'text') {
    const text = data.text ?? '';
    if (markdown) {
      return (
        <div className="file-viewer__markdown">
          <Markdown text={text} onCopy={(code) => void copyText(code)} />
        </div>
      );
    }
    return <Code text={text} path={data.path} />;
  }
  if (data.kind === 'image' && data.data && data.type) {
    return (
      <div className="file-viewer__image">
        <img src={`data:${data.type};base64,${data.data}`} alt={filesCopy.imageAlt(data.path)} />
      </div>
    );
  }
  if (data.kind === 'pdf' && data.data) return <Pdf data={data} />;
  if (data.kind === 'too_large') return <p className="t-secondary">{filesCopy.tooLarge(filesCopy.size(data.size))}</p>;
  return <p className="t-secondary">{filesCopy.binary(filesCopy.size(data.size))}</p>;
}

function Code({ text, path }: { text: string; path: string }) {
  const ext = extensionOf(path);
  const lines = useMemo(() => text.replace(/\r\n?/g, '\n').replace(/\n$/, '').split('\n'), [text]);
  return (
    <pre className="file-viewer__code" tabIndex={0}>
      <code>
        {lines.map((line, index) => (
          <span className="file-viewer__line" key={index}>
            <span className="file-viewer__number" aria-hidden="true">
              {index + 1}
            </span>
            <span className="file-viewer__text">
              {index < HIGHLIGHT_LINES
                ? tokenize(line, ext).map((token, i) => (
                    <span key={i} className={token.kind === 'plain' ? undefined : `tok tok--${token.kind}`}>
                      {token.text}
                    </span>
                  ))
                : line}
              {'\n'}
            </span>
          </span>
        ))}
      </code>
    </pre>
  );
}

function Pdf({ data }: { data: FileContent }) {
  const url = useMemo(() => {
    if (!data.data || typeof URL.createObjectURL !== 'function') return null;
    const raw = atob(data.data);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i += 1) bytes[i] = raw.charCodeAt(i);
    return URL.createObjectURL(new Blob([bytes], { type: 'application/pdf' }));
  }, [data.data]);
  useEffect(() => () => (url ? URL.revokeObjectURL(url) : undefined), [url]);
  if (!url) return <p className="t-secondary">{filesCopy.binary(filesCopy.size(data.size))}</p>;
  const name = data.path.slice(data.path.lastIndexOf('/') + 1);
  return (
    <div className="file-viewer__pdf">
      <iframe src={url} title={filesCopy.pdfAlt(data.path)} className="file-viewer__frame" />
      <p>
        <a className="button button--plain" href={url} download={name}>
          {filesCopy.download}
        </a>
      </p>
    </div>
  );
}

function readBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(reader.error ?? new Error('read'));
    reader.onload = () => {
      const result = typeof reader.result === 'string' ? reader.result : '';
      resolve(result.slice(result.indexOf(',') + 1));
    };
    reader.readAsDataURL(file);
  });
}

function UploadDialog({
  sessionId,
  folders,
  onClose,
  onDone,
}: {
  sessionId: string;
  folders: string[];
  onClose: () => void;
  onDone: (path: string) => void;
}) {
  const copy = filesCopy.upload;
  const ids = { folder: useId(), file: useId(), name: useId() };
  const input = useRef<HTMLInputElement>(null);
  const [folder, setFolder] = useState('');
  const [picked, setPicked] = useState<File | null>(null);
  const [name, setName] = useState('');
  const [step, setStep] = useState<'form' | 'confirm'>('form');
  const [sending, setSending] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [key, setKey] = useState(newIdempotencyKey);
  const max = filesCopy.size(UPLOAD_MAX_BYTES);
  const target = folder ? `${folder}/${name}` : name;

  const check = (): string | null => {
    if (!picked) return copy.unreadable;
    if (picked.size > UPLOAD_MAX_BYTES) return copy.tooBig(max);
    const named = validName(name);
    if (named === 'bad') return copy.badName;
    if (named === 'secret') return copy.secretName;
    return null;
  };

  const onPick = (file: File | null) => {
    setPicked(file);
    setName(file?.name ?? '');
    setProblem(file && file.size > UPLOAD_MAX_BYTES ? copy.tooBig(max) : null);
    setKey(newIdempotencyKey());
  };

  const send = async () => {
    if (!picked) return;
    setSending(true);
    setProblem(null);
    try {
      const data = await readBase64(picked);
      const done = await trusted(() => uploadSessionFile(hub, sessionId, { dir: folder, name, data }, key));
      onDone(done.path);
    } catch (error) {
      setProblem(errorText(error, filesCopy.errors.unknown));
      setStep('form');
      setKey(newIdempotencyKey());
    } finally {
      setSending(false);
    }
  };

  const footer =
    step === 'form' ? (
      <>
        <button type="button" className="button" onClick={onClose}>
          {copy.cancel}
        </button>
        <button
          type="button"
          className="button button--primary"
          disabled={!picked}
          onClick={() => {
            const found = check();
            setProblem(found);
            if (!found) setStep('confirm');
          }}
        >
          {copy.submit}
        </button>
      </>
    ) : (
      <>
        <button type="button" className="button" onClick={() => setStep('form')} disabled={sending}>
          {copy.cancel}
        </button>
        <PendingButton className="button--primary" pending={sending} expecting="seconds" stage={copy.sending} stages={[copy.sending]} onClick={() => void send()}>
          {copy.submit}
        </PendingButton>
      </>
    );

  return (
    <Dialog title={copy.title} onClose={onClose} footer={footer}>
      {step === 'form' ? (
        <div className="dialog__fields">
          <div className="field">
            <label className="field__label" htmlFor={ids.file}>
              {copy.fileLabel}
            </label>
            <input id={ids.file} ref={input} type="file" className="field__input" onChange={(event) => onPick(event.target.files?.[0] ?? null)} />
            <span className="field__help">{copy.help(max)}</span>
          </div>
          <div className="field">
            <label className="field__label" htmlFor={ids.folder}>
              {copy.folderLabel}
            </label>
            <select id={ids.folder} className="assistant__select t-mono" value={folder} onChange={(event) => setFolder(event.target.value)}>
              <option value="">{copy.folderTop}</option>
              {folders.map((path) => (
                <option key={path} value={path}>
                  {path}
                </option>
              ))}
            </select>
          </div>
          <div className="field">
            <label className="field__label" htmlFor={ids.name}>
              {copy.nameLabel}
            </label>
            <input
              id={ids.name}
              className="field__input t-mono"
              value={name}
              autoComplete="off"
              spellCheck={false}
              onChange={(event) => setName(event.target.value)}
            />
          </div>
          {problem ? (
            <p className="field__error" role="alert">
              {problem}
            </p>
          ) : null}
        </div>
      ) : (
        <p>{copy.confirm(target, filesCopy.size(picked?.size ?? 0))}</p>
      )}
    </Dialog>
  );
}
