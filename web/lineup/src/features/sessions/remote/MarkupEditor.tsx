/**
 * The editor over an image picked for a session message: numbered pins, boxes and arrows,
 * each with a short note (docs/sessions.md, "Marking up an image"). Mouse, touch and pen go
 * through pointer events. Cancel keeps the image as it was.
 */

import { useEffect, useMemo, useRef, useState, type PointerEvent } from 'react';
import { Dialog, FieldProblem } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { commonCopy } from '../../../shared/copy';
import { remoteCopy } from './copy';
import {
  clampPoint,
  flattenSize,
  markFromDrag,
  MAX_MARKS,
  MAX_NOTE_CHARS,
  type Mark,
  type MarkKind,
  type Point,
  type Size,
} from './markup';
import { drawMarks, flatten, type Flattened } from './markupDraw';

const TOOLS: MarkKind[] = ['pin', 'box', 'arrow'];
const DISPLAY_SIDE = 2048;

export function MarkupEditor({
  image,
  initial,
  onCancel,
  onDone,
}: {
  image: { name: string; media_type: string; data: string };
  initial: readonly Mark[];
  onCancel: () => void;
  /** The flattened image and its marks; null for the image when nothing is marked. */
  onDone: (flattened: Flattened | null, marks: Mark[]) => void;
}) {
  const copy = remoteCopy.markup;
  const canvas = useRef<HTMLCanvasElement>(null);
  const start = useRef<Point | null>(null);
  const focusLast = useRef(false);
  const [source, setSource] = useState<HTMLImageElement | null>(null);
  const [marks, setMarks] = useState<Mark[]>([...initial]);
  const [tool, setTool] = useState<MarkKind>('pin');
  const [draft, setDraft] = useState<Mark | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [working, setWorking] = useState(false);

  useEffect(() => {
    const element = new Image();
    element.onload = () => setSource(element);
    element.onerror = () => setProblem(copy.failed);
    element.src = `data:${image.media_type};base64,${image.data}`;
  }, [image.data, image.media_type, copy.failed]);

  const size: Size | null = useMemo(
    () => (source ? flattenSize(source.naturalWidth, source.naturalHeight, DISPLAY_SIDE) : null),
    [source],
  );

  useEffect(() => {
    const element = canvas.current;
    const ctx = element?.getContext('2d');
    if (!element || !ctx || !source || !size) return;
    element.width = size.width;
    element.height = size.height;
    ctx.drawImage(source, 0, 0, size.width, size.height);
    drawMarks(ctx, draft ? [...marks, draft] : marks, size);
  }, [source, size, marks, draft]);

  useEffect(() => {
    if (!focusLast.current) return;
    focusLast.current = false;
    document.querySelector<HTMLInputElement>('.markup-note:last-child input')?.focus();
  }, [marks.length]);

  const pointOf = (event: PointerEvent<HTMLCanvasElement>): Point => {
    const rect = event.currentTarget.getBoundingClientRect();
    return clampPoint({ x: (event.clientX - rect.left) / rect.width, y: (event.clientY - rect.top) / rect.height });
  };

  const onDown = (event: PointerEvent<HTMLCanvasElement>) => {
    if (!source || working) return;
    if (marks.length >= MAX_MARKS) {
      setProblem(copy.tooMany);
      return;
    }
    setProblem(null);
    event.currentTarget.setPointerCapture(event.pointerId);
    start.current = pointOf(event);
    setDraft({ kind: tool, from: start.current, to: start.current, note: '' });
  };

  const onMove = (event: PointerEvent<HTMLCanvasElement>) => {
    if (!start.current) return;
    setDraft({ kind: tool, from: start.current, to: pointOf(event), note: '' });
  };

  const onUp = (event: PointerEvent<HTMLCanvasElement>) => {
    const from = start.current;
    start.current = null;
    setDraft(null);
    if (!from) return;
    const mark = markFromDrag(tool, from, pointOf(event));
    if (!mark) return;
    focusLast.current = true;
    setMarks((current) => [...current, mark]);
  };

  const onCancelPointer = () => {
    start.current = null;
    setDraft(null);
  };

  const setNote = (index: number, note: string) =>
    setMarks((current) => current.map((mark, i) => (i === index ? { ...mark, note } : mark)));

  const done = async () => {
    if (marks.length === 0) {
      onDone(null, []);
      return;
    }
    if (!source || working) return;
    setWorking(true);
    setProblem(null);
    try {
      const flattened = await flatten(source, { width: source.naturalWidth, height: source.naturalHeight }, marks);
      if (!flattened) {
        setProblem(copy.failed);
        return;
      }
      onDone(flattened, marks);
    } catch {
      setProblem(copy.failed);
    } finally {
      setWorking(false);
    }
  };

  const footer = (
    <>
      <button type="button" className="button" onClick={() => setMarks((current) => current.slice(0, -1))} disabled={marks.length === 0}>
        {copy.undo}
      </button>
      <button type="button" className="button" onClick={() => setMarks([])} disabled={marks.length === 0}>
        {copy.clear}
      </button>
      <span className="markup-footer__gap" />
      <button type="button" className="button" onClick={onCancel}>
        {commonCopy.cancel}
      </button>
      <button type="button" className="button button--primary" onClick={() => void done()} disabled={!source || working}>
        {working ? copy.working : copy.done}
      </button>
    </>
  );

  return (
    <Dialog title={copy.title(image.name)} onClose={onCancel} footer={footer} size="wide">
      <div className="markup">
        <div className="markup-tools" role="group" aria-label={copy.tools}>
          {TOOLS.map((kind) => (
            <button
              key={kind}
              type="button"
              className="button markup-tool"
              aria-pressed={tool === kind}
              onClick={() => setTool(kind)}
            >
              {copy.tool[kind]}
            </button>
          ))}
        </div>
        <p className="t-footnote t-secondary">{copy.hint}</p>
        <div className="markup-stage">
          <canvas
            ref={canvas}
            className="markup-canvas"
            role="img"
            aria-label={copy.canvas}
            onPointerDown={onDown}
            onPointerMove={onMove}
            onPointerUp={onUp}
            onPointerCancel={onCancelPointer}
          />
        </div>
        {marks.length > 0 ? (
          <ol className="markup-notes" aria-label={copy.notes}>
            {marks.map((mark, index) => (
              <li key={index} className="markup-note">
                <span className="markup-note__number" aria-hidden="true">
                  {index + 1}
                </span>
                <input
                  className="field__input"
                  value={mark.note}
                  maxLength={MAX_NOTE_CHARS}
                  placeholder={copy.notePlaceholder}
                  aria-label={copy.note(index + 1)}
                  onChange={(event) => setNote(index, event.target.value)}
                />
                <button
                  type="button"
                  className="button button--plain"
                  aria-label={copy.removeMark(index + 1)}
                  title={copy.removeMark(index + 1)}
                  onClick={() => setMarks((current) => current.filter((_, i) => i !== index))}
                >
                  <Icon name="close" size={12} />
                </button>
              </li>
            ))}
          </ol>
        ) : null}
        <FieldProblem text={problem} />
      </div>
    </Dialog>
  );
}
