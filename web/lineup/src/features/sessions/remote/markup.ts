/**
 * Marking up a screenshot before it goes to a session (docs/sessions.md, "Marking up an
 * image"): numbered pins, boxes and arrows, each with a short note. The pure parts live here:
 * the notes as the numbered list that goes in the message, and the sizes the flattened image
 * is drawn and re-encoded at. The canvas itself is `MarkupEditor.tsx`.
 */

import { MAX_IMAGE_BYTES } from './model';

export type MarkKind = 'pin' | 'box' | 'arrow';

/** A point of the image, each axis from 0 to 1. */
export interface Point {
  x: number;
  y: number;
}

export interface Mark {
  kind: MarkKind;
  from: Point;
  /** The far corner of a box, the head of an arrow; the pin's own point for a pin. */
  to: Point;
  note: string;
}

export const MAX_MARKS = 12;
export const MAX_NOTE_CHARS = 200;
/** What the hub takes of a message's text. */
export const MAX_MESSAGE_CHARS = 20_000;
/** A drag shorter than this (a fraction of the image) is a tap, not a box or an arrow. */
export const MIN_DRAG = 0.02;

const HEADER = 'in my own words';

export function clampPoint(point: Point): Point {
  return { x: Math.min(1, Math.max(0, point.x)), y: Math.min(1, Math.max(0, point.y)) };
}

/** A note on one line, short, and without the quotes that would end its quotation. */
export function cleanNote(note: string): string {
  return note.replace(/\s+/g, ' ').replace(/"/g, '”').trim().slice(0, MAX_NOTE_CHARS);
}

/** The mark a drag from `from` to `to` makes with a tool; null when a box or an arrow is too short. */
export function markFromDrag(kind: MarkKind, from: Point, to: Point): Mark | null {
  const start = clampPoint(from);
  const end = clampPoint(to);
  if (kind === 'pin') return { kind, from: start, to: start, note: '' };
  if (Math.hypot(end.x - start.x, end.y - start.y) < MIN_DRAG) return null;
  return { kind, from: start, to: end, note: '' };
}

/**
 * The notes of the marked-up images as the numbered list the message carries, the numbers
 * those of the pins drawn on the image. Nothing when no image has a mark. With several
 * images, each list says which image it is about.
 */
export function notesText(images: readonly (readonly Mark[])[]): string {
  const blocks: string[] = [];
  images.forEach((marks, index) => {
    if (marks.length === 0) return;
    const title = images.length > 1 ? `Notes on marked-up image ${index + 1}` : 'Notes on the marked-up image';
    const lines = marks.map((mark, i) => {
      const note = cleanNote(mark.note);
      return `${i + 1}. ${note ? `"${note}"` : '(no note)'}`;
    });
    blocks.push(`${title} (${HEADER}):\n${lines.join('\n')}`);
  });
  return blocks.join('\n\n');
}

/** The message with the notes under it. */
export function withNotes(text: string, notes: string): string {
  return notes ? `${text}\n\n${notes}` : text;
}

export interface Size {
  width: number;
  height: number;
}

/** The size an image is drawn at: its long side at most `longSide`, never enlarged. */
export function flattenSize(width: number, height: number, longSide: number): Size {
  const scale = Math.min(1, longSide / Math.max(width, height, 1));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

/** A line's width and a pin's size follow the image, so marks read the same at any size. */
export function strokeWidth(size: Size): number {
  return Math.max(3, Math.round(Math.max(size.width, size.height) / 180));
}

export interface EncodeAttempt extends Size {
  type: 'image/png' | 'image/jpeg';
  quality?: number;
}

export const LONG_SIDES = [2048, 1600, 1200];

/**
 * What to try, in order, to get the flattened image under the hub's limit: PNG then JPEG
 * at each long side, the largest first, so a small screenshot stays a lossless PNG.
 */
export function encodeAttempts(width: number, height: number): EncodeAttempt[] {
  const attempts: EncodeAttempt[] = [];
  for (const side of LONG_SIDES) {
    const size = flattenSize(width, height, side);
    attempts.push({ ...size, type: 'image/png' }, { ...size, type: 'image/jpeg', quality: 0.85 });
  }
  return attempts.filter(
    (attempt, i) =>
      !attempts.slice(0, i).some((p) => p.type === attempt.type && p.width === attempt.width && p.height === attempt.height),
  );
}

export function fitsHub(byteLength: number): boolean {
  return byteLength > 0 && byteLength <= MAX_IMAGE_BYTES;
}
