/**
 * A recording picked by the user, as the hub takes it: a base64 data URL. What the browser
 * can decode (M4A voice memos, MP3…) is converted to 16-bit mono WAV first, so the server
 * needs no decoder of its own for it; anything else is sent as it is.
 */

import type { AudioPayload } from '../../api/animalTranslation';

type AudioContextClass = typeof AudioContext;

function audioContextClass(): AudioContextClass | null {
  const w = globalThis as { AudioContext?: AudioContextClass; webkitAudioContext?: AudioContextClass };
  return w.AudioContext ?? w.webkitAudioContext ?? null;
}

/** The channels averaged into one. */
export function mono(buffer: { numberOfChannels: number; length: number; getChannelData(i: number): Float32Array }): Float32Array {
  const out = new Float32Array(buffer.length);
  for (let channel = 0; channel < buffer.numberOfChannels; channel += 1) {
    const data = buffer.getChannelData(channel);
    for (let i = 0; i < out.length; i += 1) out[i] = (out[i] ?? 0) + (data[i] ?? 0) / buffer.numberOfChannels;
  }
  return out;
}

/** Mono samples in -1..1 as a 16-bit PCM WAV file. */
export function encodeWav(samples: Float32Array, rate: number): Uint8Array {
  const bytes = new Uint8Array(44 + samples.length * 2);
  const view = new DataView(bytes.buffer);
  const ascii = (offset: number, text: string) => {
    for (let i = 0; i < text.length; i += 1) view.setUint8(offset + i, text.charCodeAt(i));
  };
  ascii(0, 'RIFF');
  view.setUint32(4, 36 + samples.length * 2, true);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, rate, true);
  view.setUint32(28, rate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  ascii(36, 'data');
  view.setUint32(40, samples.length * 2, true);
  for (let i = 0; i < samples.length; i += 1) {
    const value = Math.max(-1, Math.min(1, samples[i] ?? 0));
    view.setInt16(44 + i * 2, Math.round(value < 0 ? value * 32768 : value * 32767), true);
  }
  return bytes;
}

function isWav(file: File): boolean {
  return file.type === 'audio/wav' || file.type === 'audio/x-wav' || /\.wav$/i.test(file.name);
}

/** The file as WAV when the browser can decode it; null when it cannot (or it is WAV already). */
export async function toWav(file: File): Promise<Uint8Array | null> {
  const Context = audioContextClass();
  if (!Context || isWav(file)) return null;
  const context = new Context();
  try {
    const decoded = await context.decodeAudioData(await file.arrayBuffer());
    return encodeWav(mono(decoded), decoded.sampleRate);
  } catch {
    return null;
  } finally {
    await context.close().catch(() => undefined);
  }
}

function toBase64(bytes: Uint8Array): string {
  let binary = '';
  const step = 0x8000;
  for (let i = 0; i < bytes.length; i += step) binary += String.fromCharCode(...bytes.subarray(i, i + step));
  return btoa(binary);
}

export async function toPayload(file: File): Promise<AudioPayload> {
  const wav = await toWav(file);
  const bytes = wav ?? new Uint8Array(await file.arrayBuffer());
  const type = wav ? 'audio/wav' : file.type || 'application/octet-stream';
  return { audio: `data:${type};base64,${toBase64(bytes)}`, name: file.name };
}
