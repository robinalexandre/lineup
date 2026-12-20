/**
 * What the coding agents did, per week, computer and repository (`sessions_stats`, docs/hub-api.md
 * §8.27): `GET /sessions/stats`, counted by the hub from what it already holds. Read defensively.
 */

import type { HubClient } from './client';
import type { Scope } from './types';

export interface StatFigures {
  agent_seconds: number;
  sessions: number;
  prs: number;
}

export interface StatWeek extends StatFigures {
  /** The Monday the week starts on (UTC), as a date. */
  start: string;
}

export interface StatMachine extends StatFigures {
  machine: string;
}

export interface StatRepo extends StatFigures {
  repo: string | null;
  space: 'pro' | 'perso';
}

export interface SessionStats {
  weeks: StatWeek[];
  totals: StatFigures;
  machines: StatMachine[];
  repos: StatRepo[];
  repos_left: number;
  idle_gap_seconds: number;
}

const obj = (value: unknown): Record<string, unknown> => (value && typeof value === 'object' ? (value as Record<string, unknown>) : {});
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const count = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : 0);

function figures(raw: unknown): StatFigures {
  const v = obj(raw);
  return { agent_seconds: count(v.agent_seconds), sessions: Math.round(count(v.sessions)), prs: Math.round(count(v.prs)) };
}

export function readSessionStats(raw: unknown): SessionStats {
  const v = obj(raw);
  return {
    weeks: list(v.weeks).flatMap((item) => {
      const start = obj(item).start;
      return typeof start === 'string' ? [{ start, ...figures(item) }] : [];
    }),
    totals: figures(v.totals),
    machines: list(v.machines).flatMap((item) => {
      const machine = obj(item).machine;
      return typeof machine === 'string' ? [{ machine, ...figures(item) }] : [];
    }),
    repos: list(v.repos).map((item) => {
      const r = obj(item);
      return { repo: typeof r.repo === 'string' && r.repo ? r.repo : null, space: r.space === 'perso' ? ('perso' as const) : ('pro' as const), ...figures(item) };
    }),
    repos_left: Math.round(count(v.repos_left)),
    idle_gap_seconds: count(v.idle_gap_seconds) || 600,
  };
}

export async function getSessionStats(client: HubClient, weeks: number, scope: Scope, signal?: AbortSignal): Promise<SessionStats> {
  return readSessionStats(await client.request<unknown>('/sessions/stats', { query: { weeks, space: scope }, signal }));
}
