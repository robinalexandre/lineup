/** Drawing the marks on a canvas, for the editor and for the flattened image (see markup.ts). */

import { base64Of } from './model';
import { encodeAttempts, fitsHub, flattenSize, strokeWidth, type Mark, type Size } from './markup';

const INK = '#ff3b30';

function badge(ctx: CanvasRenderingContext2D, at: { x: number; y: number }, n: number, radius: number): void {
  ctx.beginPath();
  ctx.arc(at.x, at.y, radius, 0, Math.PI * 2);
  ctx.fillStyle = INK;
  ctx.fill();
  ctx.lineWidth = Math.max(2, radius / 6);
  ctx.strokeStyle = '#ffffff';
  ctx.stroke();
  ctx.fillStyle = '#ffffff';
  ctx.font = `700 ${Math.round(radius * 1.25)}px system-ui, sans-serif`;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(String(n), at.x, at.y + radius * 0.05);
}

/** The marks over what is already on the canvas; `first` is the number of the first mark. */
export function drawMarks(ctx: CanvasRenderingContext2D, marks: readonly Mark[], size: Size, first = 1): void {
  const line = strokeWidth(size);
  const radius = line * 3.2;
  const px = (p: { x: number; y: number }) => ({ x: p.x * size.width, y: p.y * size.height });
  ctx.save();
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  marks.forEach((mark, index) => {
    const a = px(mark.from);
    const b = px(mark.to);
    ctx.strokeStyle = INK;
    ctx.lineWidth = line;
    if (mark.kind === 'box') {
      ctx.strokeRect(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.abs(b.x - a.x), Math.abs(b.y - a.y));
      badge(ctx, { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y) }, first + index, radius);
    } else if (mark.kind === 'arrow') {
      const angle = Math.atan2(b.y - a.y, b.x - a.x);
      const head = line * 5;
      ctx.beginPath();
      ctx.moveTo(a.x, a.y);
      ctx.lineTo(b.x, b.y);
      ctx.moveTo(b.x - head * Math.cos(angle - Math.PI / 6), b.y - head * Math.sin(angle - Math.PI / 6));
      ctx.lineTo(b.x, b.y);
      ctx.lineTo(b.x - head * Math.cos(angle + Math.PI / 6), b.y - head * Math.sin(angle + Math.PI / 6));
      ctx.stroke();
      badge(ctx, a, first + index, radius);
    } else {
      badge(ctx, a, first + index, radius);
    }
  });
  ctx.restore();
}

/** The image with the marks drawn on it, at `target`. */
export function renderMarked(source: CanvasImageSource, marks: readonly Mark[], target: Size): HTMLCanvasElement {
  const canvas = document.createElement('canvas');
  canvas.width = target.width;
  canvas.height = target.height;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('canvas');
  ctx.drawImage(source, 0, 0, target.width, target.height);
  drawMarks(ctx, marks, target);
  return canvas;
}

function blobOf(canvas: HTMLCanvasElement, type: string, quality?: number): Promise<Blob | null> {
  return new Promise((resolve) => canvas.toBlob(resolve, type, quality));
}

export interface Flattened {
  media_type: string;
  data: string;
}

/** The marked-up image as the hub takes it: re-encoded smaller until it fits, null if nothing does. */
export async function flatten(source: CanvasImageSource, natural: Size, marks: readonly Mark[]): Promise<Flattened | null> {
  for (const attempt of encodeAttempts(natural.width, natural.height)) {
    const canvas = renderMarked(source, marks, flattenSize(natural.width, natural.height, Math.max(attempt.width, attempt.height)));
    const blob = await blobOf(canvas, attempt.type, attempt.quality);
    if (!blob || blob.type !== attempt.type || !fitsHub(blob.size)) continue;
    return { media_type: attempt.type, data: base64Of(new Uint8Array(await blob.arrayBuffer())) };
  }
  return null;
}
