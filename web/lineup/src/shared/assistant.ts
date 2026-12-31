/**
 * The assistant's name and the features this server offers (`GET /about`), kept on this
 * device so the first screen already has them. Copy that names the assistant reads it
 * through `assistantName()` and the French helpers below, at render time; `AboutProvider`
 * asks the server and draws the app again when they change.
 */

import type { About, Feature } from '../api/about';
import { localValue } from './localValue';

/** No language before the hub answers: the app then speaks the browser's (`i18n.ts`). */
export const DEFAULT_ABOUT: About = { assistant_name: 'Assistant', languages: [] };

const IMAGE = /^[0-9a-f]{64}\.jpg$/;

/** The moves this app plays (chat.css); another one, from a later server, leaves the face still. */
const MOTIONS = ['wink', 'nod', 'shake', 'bounce', 'tilt', 'pop'];

export function readAbout(raw: unknown): About | null {
  const about = raw as Partial<About> | null;
  if (!about || typeof about.assistant_name !== 'string' || !about.assistant_name.trim()) return null;
  const languages = Array.isArray(about.languages) ? about.languages.filter((l) => typeof l === 'string') : [];
  const features = Array.isArray(about.features) ? about.features.filter((f) => typeof f === 'string') : undefined;
  const level = about.api_level;
  const apiLevel = typeof level === 'number' && Number.isInteger(level) && level >= 0 ? level : undefined;
  const version = typeof about.version === 'string' && /^\d+\.\d+\.\d+$/.test(about.version) ? about.version : undefined;
  const face = typeof about.assistant_face === 'string' && IMAGE.test(about.assistant_face) ? about.assistant_face : undefined;
  const given: unknown = face ? about.assistant_expressions : null;
  const expressions = Object.entries(given && typeof given === 'object' ? given : {}).filter(
    (look): look is [string, string] => typeof look[1] === 'string' && IMAGE.test(look[1]),
  );
  const moves: unknown = about.assistant_expression_motions;
  const motions = Object.entries(moves && typeof moves === 'object' ? moves : {}).filter(
    (motion): motion is [string, string] => expressions.some(([name]) => name === motion[0]) && MOTIONS.includes(motion[1] as string),
  );
  return {
    assistant_name: about.assistant_name.trim().slice(0, 40),
    languages,
    ...(features ? { features } : {}),
    ...(apiLevel !== undefined ? { api_level: apiLevel } : {}),
    ...(version ? { version } : {}),
    ...(face ? { assistant_face: face } : {}),
    ...(expressions.length > 0 ? { assistant_expressions: Object.fromEntries(expressions) } : {}),
    ...(motions.length > 0 ? { assistant_expression_motions: Object.fromEntries(motions) } : {}),
  };
}

export const aboutStore = localValue<About>('lineup.about.v1', DEFAULT_ABOUT, readAbout);

export const assistantName = (): string => aboutStore.get().assistant_name;

/** The API path of a picture of the assistant's face (docs/hub-api.md §44). */
export const facePath = (image: string): string => `/assistant/faces/${image}`;

/**
 * The chosen face's path, or null without one: the name's initial is drawn instead. A hook: a
 * face chosen on this device or another shows at once, without drawing the app again.
 */
export function useAssistantFacePath(): string | null {
  const image = aboutStore.use().assistant_face;
  return image ? facePath(image) : null;
}

const NO_EXPRESSIONS: Record<string, string> = {};

/** The chosen face's expressions, each one's picture; empty for a face that is one picture. */
export function useAssistantExpressions(): Record<string, string> {
  return aboutStore.use().assistant_expressions ?? NO_EXPRESSIONS;
}

/** A word French elides before: a vowel, accented or not, or an h (taken as mute). */
const elides = (word: string) => /^[aeiouyhàâäéèêëîïôöùûüœæ]/i.test(word.trim());

/*
 * The French helpers below are for the French tables only. English needs no elision: its
 * tables write `assistantName()` as it is, and `possessive()` for "Sam’s".
 */

/**
 * « que », « de », « le » or « la » before a name, elided where French says so (HubCore
 * `French.before`): « qu’Alma », « que Sam », « d’Élise », « l’Hugo ».
 */
export function before(word: 'que' | 'de' | 'le' | 'la', name: string): string {
  return elides(name) ? `${word.slice(0, -1)}’${name}` : `${word} ${name}`;
}

/** « d’Assistant », « de Sam ». */
export const ofAssistant = (): string => before('de', assistantName());

/** « qu’Assistant », « que Sam ». */
export const thatAssistant = (): string => before('que', assistantName());

/** English possessive: "Sam’s", "Alma’s", "James’s". */
export const possessive = (name: string): string => `${name}’s`;

/** "Sam’s", for the English tables. */
export const assistantPossessive = (): string => possessive(assistantName());

/** The server's API level (docs/compat.md); 0 for a server that does not say (1.3.0 and before). */
export const apiLevel = (): number => aboutStore.get().api_level ?? 0;

/** The server's release, when it told this device; null for an older server. */
export const serverVersion = (): string | null => aboutStore.get().version ?? null;

/** Whether the server names a feature: for what an older server would refuse if it were assumed. */
export function lists(feature: Feature): boolean {
  return aboutStore.get().features?.includes(feature) ?? false;
}

/** Whether the server offers a feature; a server that does not say offers them all. */
export function offers(feature: Feature): boolean {
  const features = aboutStore.get().features;
  return features === undefined || features.includes(feature);
}

/** How the chosen face moves as it takes an expression; only those that move. */
export function useAssistantMotions(): Record<string, string> {
  return aboutStore.use().assistant_expression_motions ?? NO_EXPRESSIONS;
}
