/** The plan's windows and a session's cost as the screens show them (docs/hub-api.md §8.3, §8.6). */

import type { SessionUsage } from '../../../api/overview';
import type { MachineUsage, PlanUsage, UsageWindow } from '../../../api/sessions';
import { clock, daysBetween, parseInstant } from '../../../shared/format';
import { locale } from '../../../shared/i18n';
import { usageCopy } from './copy';

export const WARN_AT = 80;

/** The windows still running by this clock, fullest first; a window past its reset says nothing. */
export function running(windows: readonly UsageWindow[] | undefined, now: Date): UsageWindow[] {
  return (windows ?? [])
    .filter((w) => typeof w.used_percentage === 'number' && (parseInstant(w.resets_at)?.getTime() ?? 0) > now.getTime())
    .sort((a, b) => b.used_percentage - a.used_percentage || (a.kind === 'seven_day' ? -1 : b.kind === 'seven_day' ? 1 : 0));
}

/** What the strip shows: nothing (no computer ever reported), unavailable, or the windows. */
export type PlanState = { kind: 'off' } | { kind: 'unavailable' } | { kind: 'windows'; windows: UsageWindow[]; warning: boolean };

export function planState(usage: PlanUsage | null | undefined, now: Date): PlanState {
  if (!usage || !Array.isArray(usage.machines) || usage.machines.length === 0) return { kind: 'off' };
  const windows = running(usage.overall?.windows, now);
  if (windows.length === 0) return { kind: 'unavailable' };
  const warnAt = typeof usage.warn_at === 'number' ? usage.warn_at : WARN_AT;
  return { kind: 'windows', windows, warning: windows[0]!.used_percentage >= warnAt };
}

export function machineWindows(machine: MachineUsage, now: Date): UsageWindow[] {
  return running(machine.windows, now);
}

export function windowName(kind: string, long = false): string {
  const names = long ? usageCopy.windowLong : usageCopy.window;
  return names[kind] ?? kind;
}

export function percentText(value: number): string {
  const shown = Math.min(Math.max(value, 0), 999);
  return usageCopy.percent(new Intl.NumberFormat(locale(), { maximumFractionDigits: 0 }).format(shown));
}

/** "à 16:00" today, "lun. à 09:00" later in the week. */
export function resetText(at: string, now: Date): string {
  const date = parseInstant(at);
  if (!date) return '';
  if (daysBetween(now, date) === 0) return usageCopy.resets(usageCopy.resetsAt(clock(date)));
  const day = new Intl.DateTimeFormat(locale(), { weekday: 'short' }).format(date);
  return usageCopy.resets(usageCopy.resetsOn(day, clock(date)));
}

export function gaugeLabel(window: UsageWindow, now: Date): string {
  return usageCopy.gaugeLabel(windowName(window.kind, true), percentText(window.used_percentage), resetText(window.resets_at, now));
}

/** "$1.23", "$0.004" under a cent. */
export function costText(usd: number): string {
  const digits = usd > 0 && usd < 0.01 ? 3 : 2;
  return new Intl.NumberFormat(locale(), { style: 'currency', currency: 'USD', minimumFractionDigits: digits, maximumFractionDigits: digits }).format(usd);
}

export function compactCount(n: number): string {
  return new Intl.NumberFormat(locale(), { notation: 'compact', maximumFractionDigits: 1 }).format(n);
}

/** "≈ 4 %", "≈ 0,4 %", "< 0,1 %": a share of a window, never more precise than it is. */
export function shareText(value: number): string {
  const format = (n: number, digits: number) => new Intl.NumberFormat(locale(), { maximumFractionDigits: digits }).format(n);
  if (value > 0 && value < 0.1) return usageCopy.below(usageCopy.percent(format(0.1, 1)));
  return usageCopy.about(usageCopy.percent(format(Math.min(value, 999), value < 10 ? 1 : 0)));
}

/** The windows whose share a row shows: the weekly one, and the 5-hour one while it is the tightest (or alone). */
export function quotaShares(usage: SessionUsage | null | undefined, tightest: string | null = null): { kind: string; text: string }[] {
  const quota = usage && typeof usage === 'object' ? usage.quota : null;
  if (!quota || typeof quota !== 'object') return [];
  const kinds = (['seven_day', 'five_hour'] as const).filter((kind) => typeof quota[kind]?.share === 'number');
  const shown = kinds.filter((kind) => kind === 'seven_day' || kind === tightest || !kinds.includes('seven_day'));
  return shown.map((kind) => ({ kind, text: usageCopy.quota[kind]!(shareText(quota[kind]!.share)) }));
}

/** Whether a session's quota share leaves part of it out. */
export function quotaPartial(usage: SessionUsage | null | undefined): boolean {
  const quota = usage?.quota;
  return !!quota && Object.values(quota).some((share) => share?.partial === true);
}

/** A session's usage as the row shows it, or null when it was not counted: its plan share first. */
export function usageLine(
  usage: SessionUsage | null | undefined,
  tightest: string | null = null,
): { quota: string[]; cost: string | null; lines: string | null } | null {
  if (!usage || typeof usage !== 'object') return null;
  const quota = quotaShares(usage, tightest).map((share) => share.text);
  const cost =
    typeof usage.cost_usd === 'number' ? usageCopy.cost(costText(usage.cost_usd)) : usage.unpriced ? usageCopy.costUnknown : null;
  const added = Number(usage.lines_added) || 0;
  const removed = Number(usage.lines_removed) || 0;
  const lines = added || removed ? usageCopy.lines(compactCount(added), compactCount(removed)) : null;
  if (quota.length === 0 && !cost && !lines) return null;
  return { quota, cost, lines };
}
