/**
 * An interactive terminal in the session's folder (docs/hub-api.md §8.22, `sessions_terminal`): a
 * confirmation first, then xterm.js over the hub's polled stream. Nothing typed or shown is kept
 * here either: the screen's own scrollback lives in this window and is dropped with it, and
 * leaving the dialog closes the terminal.
 */

import type { Terminal as XTerm } from '@xterm/xterm';
import { useEffect, useRef, useState } from 'react';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import { closeTerminal, openTerminal, readTerminalOutput, resizeTerminal, typeInTerminal } from '../../../api/sessionsRemote';
import { Dialog } from '../../../design/Dialog';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { remoteErrorText } from './model';
import { trusted } from './queries';
import { terminalCopy } from './terminalCopy';
import {
  ARROWS,
  KEY_ESC,
  KEY_TAB,
  MAX_CUSTOM_KEYS,
  TEXT_SIZES,
  customKeys,
  parseKeys,
  textSize,
  withModifiers,
  type Modifiers,
} from './terminalKeys';

/** A paste or a long line goes in pieces the hub accepts. */
const PIECE = 1024;
const READ_WAIT = 20;
const MIN_READ = 250;
const RETRIES = 3;

export function TerminalDialog({ sessionId, machine, onClose }: { sessionId: string; machine: string; onClose: () => void }) {
  const copy = terminalCopy;
  const [confirmed, setConfirmed] = useState(false);
  if (confirmed) return <LiveTerminal sessionId={sessionId} machine={machine} onClose={onClose} />;
  return (
    <Dialog
      title={copy.confirmTitle(machine)}
      onClose={onClose}
      role="alertdialog"
      footer={
        <>
          <button type="button" className="button" data-autofocus onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <button type="button" className="button button--primary" onClick={() => setConfirmed(true)}>
            {copy.confirmAction}
          </button>
        </>
      }
    >
      <p>{copy.confirmBody}</p>
      <p className="t-footnote t-secondary">{copy.confirmKept}</p>
      <p className="t-footnote t-secondary">{copy.confirmIdle}</p>
    </Dialog>
  );
}

type Phase = 'opening' | 'open' | 'ended' | 'failed';

function LiveTerminal({ sessionId, machine, onClose }: { sessionId: string; machine: string; onClose: () => void }) {
  const copy = terminalCopy;
  const toast = useToast();
  const host = useRef<HTMLDivElement>(null);
  const screen = useRef<XTerm | null>(null);
  const terminalId = useRef<string | null>(null);
  const chain = useRef<Promise<void>>(Promise.resolve());
  const [phase, setPhase] = useState<Phase>('opening');
  const [note, setNote] = useState<string | null>(null);
  const [mods, setMods] = useState<Modifiers>({ ctrl: false, alt: false });
  const held = useRef(mods);
  const size = textSize.use();
  const mine = customKeys.use();
  const [adding, setAdding] = useState(false);
  const [label, setLabel] = useState('');
  const [keys, setKeys] = useState('');

  held.current = mods;

  /** Keys to the shell, in order, a piece at a time; a failure is said once and the rest dropped. */
  const send = (data: string) => {
    if (!data) return;
    chain.current = chain.current.then(async () => {
      const id = terminalId.current;
      if (!id) return;
      try {
        for (let at = 0; at < data.length; at += PIECE) await typeInTerminal(hub, id, data.slice(at, at + PIECE));
      } catch (error) {
        setNote(remoteErrorText(error));
      }
    });
  };

  const type = (data: string) => {
    send(withModifiers(data, held.current));
    if (held.current.ctrl || held.current.alt) setMods({ ctrl: false, alt: false });
  };

  useEffect(() => {
    let alive = true;
    const abort = new AbortController();
    const key = newIdempotencyKey();
    let observer: ResizeObserver | null = null;
    const run = async () => {
      try {
        const [{ Terminal: Screen }, { FitAddon }] = await Promise.all([
          import('@xterm/xterm'),
          import('@xterm/addon-fit'),
          import('@xterm/xterm/css/xterm.css'),
        ]);
        if (!alive || !host.current) return;
        const xterm = new Screen({
          cursorBlink: true,
          scrollback: 5000,
          fontSize: textSize.get(),
          fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace',
        });
        const fit = new FitAddon();
        xterm.loadAddon(fit);
        xterm.open(host.current);
        fit.fit();
        screen.current = xterm;
        const opened = await trusted(() =>
          openTerminal(hub, { session_id: sessionId, cols: xterm.cols, rows: xterm.rows, confirmed: true }, key),
        );
        terminalId.current = opened.id;
        if (!alive) return;
        setPhase('open');
        xterm.onData((data) => type(data));
        xterm.onResize(({ cols, rows }) => {
          const id = terminalId.current;
          if (id) void resizeTerminal(hub, id, cols, rows).catch(() => undefined);
        });
        if (typeof ResizeObserver !== 'undefined') {
          observer = new ResizeObserver(() => fit.fit());
          observer.observe(host.current);
        }
        xterm.focus();
        let offset = 0;
        let failures = 0;
        while (alive) {
          try {
            const asked = Date.now();
            const read = await readTerminalOutput(hub, opened.id, offset, READ_WAIT, abort.signal);
            failures = 0;
            if (read.reset) xterm.reset();
            if (read.data) xterm.write(read.data);
            offset = read.offset;
            if (read.terminal.state === 'closed') {
              const code = read.terminal.exit_code;
              setNote([code !== null ? copy.exited(code) : copy.closed, read.terminal.detail].filter(Boolean).join(' '));
              setPhase('ended');
              return;
            }
            // A hub answers after its wait; one that answers at once with nothing is not hammered.
            const quick = MIN_READ - (Date.now() - asked);
            if (!read.data && quick > 0) await new Promise((resolve) => setTimeout(resolve, quick));
          } catch (error) {
            if (!alive) return;
            failures += 1;
            if (failures >= RETRIES) {
              setNote(`${copy.lost} ${remoteErrorText(error)}`);
              setPhase('ended');
              return;
            }
            await new Promise((resolve) => setTimeout(resolve, 1000));
          }
        }
      } catch (error) {
        if (!alive) return;
        setNote(`${copy.failed} ${remoteErrorText(error)}`);
        setPhase('failed');
      }
    };
    void run();
    return () => {
      alive = false;
      abort.abort();
      observer?.disconnect();
      const id = terminalId.current;
      // Leaving the screen ends the shell; the hub closes it by itself if this call is lost.
      if (id) void closeTerminal(hub, id).catch(() => undefined);
      screen.current?.dispose();
      screen.current = null;
    };
    // The terminal opens once for this dialog.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    const xterm = screen.current;
    if (xterm) xterm.options.fontSize = size;
  }, [size]);

  const live = phase === 'open';
  const press = (data: string) => () => {
    send(data);
    screen.current?.focus();
  };
  const step = (by: number) => {
    const at = TEXT_SIZES.indexOf(size as (typeof TEXT_SIZES)[number]);
    const next = TEXT_SIZES[Math.min(TEXT_SIZES.length - 1, Math.max(0, at + by))];
    if (next !== undefined) textSize.set(next);
  };
  const copySelection = async () => {
    const text = screen.current?.getSelection() ?? '';
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      toast.show({ text: copy.copied });
    } catch {
      /* the browser refused: nothing was copied */
    }
  };
  const pasteClipboard = async () => {
    try {
      const text = await navigator.clipboard.readText();
      if (text) screen.current?.paste(text);
    } catch {
      /* the browser refused to hand the clipboard over */
    }
  };
  const saveKey = () => {
    const name = label.trim();
    if (!name || !keys) return;
    customKeys.set((current) => [...current, { label: name, keys }].slice(0, MAX_CUSTOM_KEYS));
    setLabel('');
    setKeys('');
    setAdding(false);
  };

  return (
    <Dialog
      title={copy.title(machine)}
      onClose={onClose}
      size="wide"
      footer={
        <button type="button" className="button button--primary" data-autofocus onClick={onClose}>
          {live || phase === 'opening' ? copy.close : commonCopy.close}
        </button>
      }
    >
      <div className="terminal">
        <div ref={host} className="terminal__screen" role="group" aria-label={copy.screen} data-testid="terminal-screen" />
        {phase === 'opening' ? <p className="t-footnote t-secondary">{copy.opening}</p> : null}
        {note ? (
          <p className="t-footnote terminal__note" role="status" data-hub-content>
            {note}
          </p>
        ) : null}
        <div className="terminal__bar" role="toolbar" aria-label={copy.keys}>
          <button type="button" className="button button--plain" disabled={!live} onClick={press(KEY_ESC)}>
            {copy.esc}
          </button>
          <button type="button" className="button button--plain" disabled={!live} onClick={press(KEY_TAB)}>
            {copy.tab}
          </button>
          <button
            type="button"
            className={`button button--plain${mods.ctrl ? ' is-on' : ''}`}
            aria-pressed={mods.ctrl}
            disabled={!live}
            onClick={() => setMods({ ...mods, ctrl: !mods.ctrl })}
          >
            {copy.ctrl}
          </button>
          <button
            type="button"
            className={`button button--plain${mods.alt ? ' is-on' : ''}`}
            aria-pressed={mods.alt}
            disabled={!live}
            onClick={() => setMods({ ...mods, alt: !mods.alt })}
          >
            {copy.alt}
          </button>
          {(['left', 'down', 'up', 'right'] as const).map((arrow) => (
            <button key={arrow} type="button" className="button button--plain" disabled={!live} aria-label={copy[arrow]} onClick={press(ARROWS[arrow])}>
              {{ left: '←', down: '↓', up: '↑', right: '→' }[arrow]}
            </button>
          ))}
        </div>
        <div className="terminal__bar" role="toolbar" aria-label={copy.customKeys}>
          {mine.map((custom) => (
            <span key={`${custom.label}\u0000${custom.keys}`} className="terminal__custom">
              <button type="button" className="button button--plain" disabled={!live} onClick={press(parseKeys(custom.keys))}>
                {custom.label}
              </button>
              <button
                type="button"
                className="button button--plain"
                aria-label={copy.keyRemove(custom.label)}
                onClick={() => customKeys.set((current) => current.filter((item) => item !== custom))}
              >
                ×
              </button>
            </span>
          ))}
          {mine.length < MAX_CUSTOM_KEYS ? (
            <button type="button" className="button button--plain" aria-expanded={adding} onClick={() => setAdding(!adding)}>
              {copy.addKey}
            </button>
          ) : null}
        </div>
        {adding ? (
          <div className="terminal__bar">
            <input className="field" aria-label={copy.keyLabel} value={label} maxLength={12} onChange={(event) => setLabel(event.target.value)} />
            <input
              className="field t-mono"
              aria-label={copy.keySends}
              placeholder={copy.keySends}
              value={keys}
              maxLength={64}
              spellCheck={false}
              autoCapitalize="off"
              onChange={(event) => setKeys(event.target.value)}
            />
            <button type="button" className="button" disabled={!label.trim() || !keys} onClick={saveKey}>
              {copy.keySave}
            </button>
          </div>
        ) : null}
        <div className="terminal__bar">
          <button type="button" className="button button--plain" disabled={!live} onClick={() => void copySelection()}>
            {copy.copy}
          </button>
          <button type="button" className="button button--plain" disabled={!live} onClick={() => void pasteClipboard()}>
            {copy.paste}
          </button>
          <button type="button" className="button button--plain" aria-label={copy.smaller} onClick={() => step(-1)}>
            A−
          </button>
          <button type="button" className="button button--plain" aria-label={copy.larger} onClick={() => step(1)}>
            A+
          </button>
        </div>
      </div>
    </Dialog>
  );
}
