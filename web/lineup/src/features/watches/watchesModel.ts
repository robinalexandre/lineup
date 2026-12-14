/** What the Veilles screen computes: prices in words, the form's draft and its checks. */

import {
  CONDITIONS,
  WATCH_EVERY,
  WATCH_KINDS,
  type CatalogSite,
  type Condition,
  type PricePoint,
  type SiteVisit,
  type WatchDetail,
  type WatchEvery,
  type WatchInput,
  type WatchKind,
  type WatchOffer,
  type WatchPlace,
} from '../../api/watches';
import { locale } from '../../shared/i18n';
import { watchesCopy as copy } from './copy';

export const MAX_SITES = 8;
const SEARCH_EVERY_MIN_HOURS = 3;
const EVERY_HOURS: Record<WatchEvery, number> = {
  hour: 1,
  '3 hours': 3,
  '6 hours': 6,
  '12 hours': 12,
  day: 24,
  '3 days': 72,
  week: 168,
};
const DOMAIN = /^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/;
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;

/**
 * The watch as it shows right after Hide (the listing out of its group, first in Hidden listings)
 * or Show again (out of Hidden listings; the server's answer puts it back in its group).
 */
export function withHidden(watch: WatchDetail, offer: WatchOffer, hidden: boolean, at = new Date()): WatchDetail {
  const others = (watch.hidden ?? []).filter((o) => o.id !== offer.id);
  if (!hidden) return { ...watch, hidden: others, hidden_count: others.length };
  const groups = watch.groups
    .map((group) => ({ ...group, offers: group.offers.filter((o) => o.id !== offer.id) }))
    .filter((group) => group.offers.length > 0);
  const list = [{ ...offer, new: false, hidden_at: at.toISOString() }, ...others];
  return { ...watch, groups, offer_count: groups.length, hidden: list, hidden_count: list.length };
}

/** "1 450 €", "$642", "529" without a currency; an unknown code is written after the number. */
export function money(price: number | null | undefined, currency: string): string {
  if (price === null || price === undefined) return '—';
  const digits = Number.isInteger(price) ? 0 : 2;
  if (!currency) return new Intl.NumberFormat(locale(), { maximumFractionDigits: digits }).format(price);
  try {
    return new Intl.NumberFormat(locale(), {
      style: 'currency',
      currency,
      minimumFractionDigits: digits,
      maximumFractionDigits: digits,
    }).format(price);
  } catch {
    return `${new Intl.NumberFormat(locale(), { maximumFractionDigits: digits }).format(price)} ${currency}`;
  }
}

function percent(value: number): string {
  return new Intl.NumberFormat(locale(), { style: 'percent', maximumFractionDigits: 1 }).format(value / 100);
}

/** The change of the best price since the run before, in words, and which way it went. */
export function changeText(
  change: { amount: number; percent: number } | null,
  currency: string,
): { text: string; tone: 'ok' | 'attention' } | null {
  if (!change) return null;
  if (change.amount === 0) return null;
  const amount = money(Math.abs(change.amount), currency);
  const share = percent(Math.abs(change.percent));
  return change.amount < 0 ? { text: copy.down(amount, share), tone: 'ok' } : { text: copy.up(amount, share), tone: 'attention' };
}

/** The status line of a watch, none when it runs fine (or the hub says something unknown). */
export function statusLine(status: string): string | null {
  return copy.status[status] ?? null;
}

export function kindLabel(kind: string): string {
  return copy.kind[kind] ?? copy.kind.other!;
}

export function everyLabel(every: string, at: string): string {
  const words = copy.every[every] ?? every;
  return EVERY_HOURS[every as WatchEvery] >= 24 && TIME.test(at) ? copy.everyAt(words, at) : words;
}

export function siteLabel(source: string, label: string): string {
  return source === 'any' ? copy.anySite : label;
}

/** What came of one visit, in plain words; an outcome a newer hub adds reads as a neutral "Visited". */
export function visitOutcome(visit: Pick<SiteVisit, 'outcome' | 'count'>): string {
  const words = copy.visited.outcome;
  switch (visit.outcome) {
    case 'read':
      return words.read(typeof visit.count === 'number' ? visit.count : 0);
    case 'blocked':
    case 'failed':
    case 'budget':
    case 'quiet_hours':
    case 'needs_computer':
      return words[visit.outcome];
    default:
      return words.unknown;
  }
}

/** How a site was reached, and from which of the watch's sources: "Web search, from Any site". */
export function visitVia(visit: Pick<SiteVisit, 'how' | 'source'>): string {
  const how = copy.how[visit.how];
  const source = visit.source === 'any' ? copy.anySite : visit.source;
  if (!how) return source;
  return source ? copy.visited.via(how, source) : how;
}

/** The points of a sparkline, priced ones only, as an SVG path in a `width` × `height` box. */
export function sparkPath(points: PricePoint[], width: number, height: number): { path: string; last: [number, number] } | null {
  const priced = points.filter((p): p is { at: string; price: number } => typeof p.price === 'number');
  if (priced.length === 0) return null;
  const prices = priced.map((p) => p.price);
  const low = Math.min(...prices);
  const high = Math.max(...prices);
  const pad = 3;
  const y = (price: number) => (high === low ? height / 2 : pad + ((high - price) / (high - low)) * (height - 2 * pad));
  const step = priced.length > 1 ? (width - 2 * pad) / (priced.length - 1) : 0;
  const coords = priced.length > 1 ? priced.map((p, i) => [pad + i * step, y(p.price)] as [number, number]) : [
    [pad, y(priced[0]!.price)] as [number, number],
    [width - pad, y(priced[0]!.price)] as [number, number],
  ];
  const path = coords.map(([x, py], i) => `${i === 0 ? 'M' : 'L'}${x.toFixed(1)} ${py.toFixed(1)}`).join(' ');
  return { path, last: coords[coords.length - 1]! };
}

export interface WatchDraft {
  query: string;
  name: string;
  kind: WatchKind;
  maxPrice: string;
  currency: string;
  /**
   * Where, on a hub that keeps a point: '' nowhere in particular, 'words' the place kept as
   * typed (a watch made before), 'point' a point by its coordinates, `place:<id>` one of the
   * user's places.
   */
  placeChoice: string;
  /** The place's label (its words on an older hub). */
  place: string;
  latitude: string;
  longitude: string;
  /** The town and postcode the hub keeps for the point, dropped when the point moves. */
  area: string;
  /** The radius in metres, '' for none. */
  radius: string;
  from: string;
  to: string;
  condition: Condition;
  any: boolean;
  catalog: string[];
  /** Domains and addresses, one per line. */
  other: string;
  every: WatchEvery;
  at: string;
  alertNew: boolean;
  drop: string;
  below: string;
  stock: boolean;
}

export function emptyDraft(currency = 'EUR'): WatchDraft {
  return {
    query: '',
    name: '',
    kind: 'object',
    maxPrice: '',
    currency,
    placeChoice: '',
    place: '',
    latitude: '',
    longitude: '',
    area: '',
    radius: '',
    from: '',
    to: '',
    condition: 'any',
    any: true,
    catalog: [],
    other: '',
    every: 'day',
    at: '09:00',
    alertNew: true,
    drop: '',
    below: '',
    stock: false,
  };
}

const text = (value: number | null | undefined) => (value === null || value === undefined ? '' : String(value));

const KM = 1000;
const RADIUS_STEPS = [
  ...[1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => n * 100),
  ...Array.from({ length: 20 }, (_, i) => (i + 1) * KM),
  ...[25, 30, 35, 40, 45, 50, 60, 70, 80, 90, 100].map((n) => n * KM),
];

/** A watch's radius in metres; an older hub sends whole kilometres only. */
export function radiusMetres(criteria: Pick<WatchDetail['criteria'], 'radius_km' | 'radius_m'>): number | null {
  if (typeof criteria.radius_m === 'number' && criteria.radius_m > 0) return criteria.radius_m;
  return typeof criteria.radius_km === 'number' && criteria.radius_km > 0 ? criteria.radius_km * KM : null;
}

/**
 * The radius picker's values in metres: 100 m steps to 1 km, then 1 km to 20 km, then 5 and 10 km
 * to 100 km, and the watch's own value when it is none of them. An older hub keeps whole
 * kilometres: 1 km and up only.
 */
export function radiusSteps(metres: boolean, current: number | null = null): number[] {
  const steps = RADIUS_STEPS.filter((step) => metres || step >= KM);
  if (current !== null && current > 0 && !steps.includes(current)) steps.push(current);
  return steps.sort((a, b) => a - b);
}

/** "500 m", "2 km", "2,5 km": the radius in the user's language. */
export function radiusText(metres: number): string {
  const format = (n: number) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 1 }).format(n);
  return metres < KM ? copy.metres(format(metres)) : copy.kilometres(format(metres / KM));
}

/** The place's choice of a watch as the hub keeps it. */
function placeChoiceOf(criteria: WatchDetail['criteria'], places: WatchPlace[]): string {
  const point = typeof criteria.latitude === 'number' && typeof criteria.longitude === 'number';
  if (point && criteria.place_id && places.some((place) => place.id === criteria.place_id)) return `place:${criteria.place_id}`;
  if (point) return 'point';
  return criteria.place ? 'words' : '';
}

export function draftOf(watch: WatchDetail, catalog: CatalogSite[], places: WatchPlace[] = []): WatchDraft {
  const keys = new Set(catalog.map((site) => site.key));
  const sources = watch.sites.map((site) => site.source);
  const c = watch.criteria;
  return {
    query: watch.query,
    name: watch.name === watch.query ? '' : watch.name,
    kind: (WATCH_KINDS as readonly string[]).includes(watch.kind) ? (watch.kind as WatchKind) : 'other',
    maxPrice: text(watch.criteria.max_price),
    currency: watch.criteria.currency,
    placeChoice: placeChoiceOf(c, places),
    place: c.place,
    latitude: typeof c.latitude === 'number' ? String(c.latitude) : '',
    longitude: typeof c.longitude === 'number' ? String(c.longitude) : '',
    area: typeof c.area === 'string' ? c.area : '',
    radius: text(radiusMetres(c)),
    from: watch.criteria.date_from,
    to: watch.criteria.date_to,
    condition: (CONDITIONS as readonly string[]).includes(watch.criteria.condition) ? (watch.criteria.condition as Condition) : 'any',
    any: sources.includes('any'),
    catalog: sources.filter((source) => source !== 'any' && keys.has(source)),
    other: sources.filter((source) => source !== 'any' && !keys.has(source)).join('\n'),
    every: (WATCH_EVERY as readonly string[]).includes(watch.every) ? (watch.every as WatchEvery) : 'day',
    at: TIME.test(watch.at) ? watch.at : '09:00',
    alertNew: watch.alerts.new,
    drop: text(watch.alerts.drop_percent),
    below: text(watch.alerts.below),
    stock: watch.alerts.back_in_stock,
  };
}

function positive(value: string): number | null | undefined {
  const trimmed = value.trim().replace(',', '.');
  if (!trimmed) return null;
  const number = Number(trimmed);
  return Number.isFinite(number) && number > 0 ? number : undefined;
}

/** A source typed by the user: what kind it is, as the hub reads it, or null. */
export function sourceKind(value: string, catalog: CatalogSite[]): 'any' | 'catalog' | 'address' | 'site' | null {
  const lowered = value.trim().toLowerCase();
  if (lowered === 'any') return 'any';
  if (catalog.some((site) => site.key === lowered)) return 'catalog';
  if (/^https?:\/\//.test(lowered)) {
    try {
      const url = new URL(value.trim());
      return url.pathname === '/' && !url.search ? 'site' : 'address';
    } catch {
      return null;
    }
  }
  return DOMAIN.test(lowered.replace(/^www\./, '').replace(/\/$/, '')) ? 'site' : null;
}

function degrees(value: string, limit: number): number | null {
  const trimmed = value.trim().replace(',', '.');
  const number = Number(trimmed);
  return trimmed !== '' && Number.isFinite(number) && Math.abs(number) <= limit ? number : null;
}

/**
 * The place's part of the criteria. `places` is null on an older hub, which keeps the place as
 * words: the label alone goes then. A watch kept as words sends its words, which the hub reads
 * ("near home" takes the home's point).
 */
export function placeOf(draft: WatchDraft, places: WatchPlace[] | null): WatchInput['criteria'] | { error: string } {
  const choice = places === null ? 'words' : draft.placeChoice;
  if (choice.startsWith('place:')) {
    const place = places?.find((p) => `place:${p.id}` === choice);
    if (place) return { place: place.name, latitude: place.latitude, longitude: place.longitude, place_id: place.id };
    return { place: '' };
  }
  if (choice === 'point') {
    const latitude = degrees(draft.latitude, 90);
    const longitude = degrees(draft.longitude, 180);
    if (latitude === null || longitude === null) return { error: copy.form.error.coordinates };
    const label = draft.place.trim() || `${latitude.toFixed(4)}, ${longitude.toFixed(4)}`;
    return { place: label, latitude, longitude, ...(draft.area ? { area: draft.area } : {}) };
  }
  return { place: choice === 'words' ? draft.place.trim() : '' };
}

/**
 * The body the hub takes, or the first problem in words. `metres`: the hub keeps the radius in
 * metres; an older one gets whole kilometres, rounded up.
 */
export function inputOf(
  draft: WatchDraft,
  catalog: CatalogSite[],
  places: WatchPlace[] | null = null,
  metres = false,
): { input: WatchInput } | { error: string } {
  const query = draft.query.trim();
  if (!query) return { error: copy.form.error.query };
  const numbers = [draft.maxPrice, draft.radius, draft.drop, draft.below].map(positive);
  if (numbers.some((n) => n === undefined)) return { error: copy.form.error.number };
  const [maxPrice = null, radius = null, drop = null, below = null] = numbers as (number | null)[];
  const where = placeOf(draft, places);
  if ('error' in where) return { error: where.error as string };
  if (draft.from && draft.to && draft.to < draft.from) return { error: copy.form.error.dates };
  const others = draft.other
    .split(/\n+/)
    .map((line) => line.trim())
    .filter(Boolean);
  for (const other of others) {
    if (sourceKind(other, catalog) === null) return { error: copy.form.error.site(other) };
  }
  const sites = [...new Set([...(draft.any ? ['any'] : []), ...draft.catalog, ...others])];
  if (sites.length === 0 || sites.length > MAX_SITES) return { error: copy.form.error.sites(MAX_SITES) };
  const searches = sites.some((site) => site === 'any' || sourceKind(site, catalog) === 'site');
  if (searches && EVERY_HOURS[draft.every] < SEARCH_EVERY_MIN_HOURS) {
    return { error: copy.form.error.tooOften((copy.every['3 hours'] ?? '3 hours').toLowerCase()) };
  }
  return {
    input: {
      query,
      ...(draft.name.trim() ? { name: draft.name.trim() } : {}),
      kind: draft.kind,
      criteria: {
        max_price: maxPrice,
        currency: draft.currency.trim().toUpperCase(),
        ...where,
        ...(metres
          ? { radius_m: radius === null ? null : Math.round(radius) }
          : { radius_km: radius === null ? null : Math.max(1, Math.ceil(radius / KM)) }),
        date_from: draft.from,
        date_to: draft.to,
        condition: draft.condition,
      },
      sites,
      every: draft.every,
      at: draft.at,
      alerts: { new: draft.alertNew, drop_percent: drop, below, back_in_stock: draft.stock },
    },
  };
}
