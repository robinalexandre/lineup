/** A computer's figures as the strip shows them (docs/hub-api.md §8.9). Each is null when unknown. */

import type { ComputerStatus } from '../../../api/sessions';
import { duration, number } from '../../../shared/format';
import { computersCopy } from './copy';

const GIB = 2 ** 30;
const TIB = 2 ** 40;

/** "212 Go", "1,8 To": binary units under the names people know. */
export function sizeText(bytes: number): string {
  if (bytes >= TIB) return computersCopy.tb(number(bytes / TIB, 1));
  const gib = bytes / GIB;
  return computersCopy.gb(number(gib, gib < 100 ? 1 : 0));
}

function percentOf(value: number): string {
  return number(Math.min(Math.max(value, 0), 100), 0);
}

export interface ComputerFigure {
  key: 'battery' | 'cpu' | 'memory' | 'disk' | 'uptime';
  label: string;
  value: string;
  /** 0 to 100 when the figure is a gauge, else null. */
  gauge: number | null;
  /** The gauge is in the warning zone. */
  high: boolean;
}

/** The figures the hub knew, in the order they are shown; an unknown one is left out, never 0. */
export function figures(computer: ComputerStatus): ComputerFigure[] {
  const shown: ComputerFigure[] = [];
  const copy = computersCopy;
  const { battery, cpu, memory, disk, uptime_seconds: uptime } = computer;
  if (battery && typeof battery.percent === 'number') {
    const state = battery.charging ? copy.charging : battery.plugged ? copy.plugged : '';
    const text = copy.batteryValue(percentOf(battery.percent));
    shown.push({
      key: 'battery',
      label: copy.battery,
      value: state ? `${text}, ${state}` : text,
      gauge: Math.min(Math.max(battery.percent, 0), 100),
      high: battery.percent <= 15 && !battery.plugged,
    });
  }
  if (cpu && typeof cpu.percent === 'number') {
    shown.push({
      key: 'cpu',
      label: copy.cpu,
      value: copy.cpuValue(percentOf(cpu.percent), cpu.cores),
      gauge: Math.min(Math.max(cpu.percent, 0), 100),
      high: cpu.percent >= 90,
    });
  }
  if (memory && memory.total > 0) {
    const used = ((memory.total - memory.available) / memory.total) * 100;
    shown.push({
      key: 'memory',
      label: copy.memory,
      value: copy.memoryValue(percentOf(used), sizeText(memory.available), sizeText(memory.total)),
      gauge: Math.min(Math.max(used, 0), 100),
      high: used >= 90,
    });
  }
  if (disk && disk.total > 0) {
    const used = ((disk.total - disk.free) / disk.total) * 100;
    shown.push({
      key: 'disk',
      label: copy.disk,
      value: copy.diskValue(sizeText(disk.free), sizeText(disk.total)),
      gauge: Math.min(Math.max(used, 0), 100),
      high: computer.warnings.includes('disk_low'),
    });
  }
  if (typeof uptime === 'number' && uptime >= 0) {
    shown.push({ key: 'uptime', label: copy.uptime, value: duration(uptime * 1000), gauge: null, high: false });
  }
  return shown;
}

/** The versions the computer reported, as short texts; an unknown (null or absent) one is left out. */
export function versionTexts(computer: ComputerStatus): string[] {
  const texts: string[] = [];
  if (computer.uploader_version) texts.push(computersCopy.uploaderVersion(computer.uploader_version));
  if (computer.runner_version) texts.push(computersCopy.runnerVersion(computer.runner_version));
  return texts;
}

/** The computer's clients the hub expects newer; an older hub sends none. */
export function needsUpdate(computer: ComputerStatus): boolean {
  return Array.isArray(computer.needs_update) && computer.needs_update.length > 0;
}

/** The warnings this app has words for; one a newer hub adds is left out rather than shown raw. */
export function warningNames(computer: ComputerStatus): string[] {
  return (computer.warnings ?? []).filter((kind) => kind in computersCopy.warnings).map((kind) => computersCopy.warnings[kind]!);
}

/** The line under the strip's title: the count, and which computers warn. */
export function summary(computers: readonly ComputerStatus[]): { count: string; warnings: string[] } {
  const warnings = computers
    .map((c) => ({ machine: c.machine, names: warningNames(c) }))
    .filter((c) => c.names.length > 0)
    .map((c) => computersCopy.warningsOn(c.names.join(', '), c.machine));
  return { count: computersCopy.count(computers.length), warnings };
}
