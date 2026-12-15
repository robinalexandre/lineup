/**
 * Réglages › Appareils without the screen: the phones and apps, one computer per machine from the
 * computers' status and the paired devices together, and the arrival of a computer being set up
 * (`POST /computers/setup`, feature `computers_setup`).
 */

import type { Device } from '../../../api/devices';
import type { ComputerStatus } from '../../../api/sessions';

/** The hub's rule for a computer's name (`mac`, `work-laptop`). */
export const MACHINE_NAME = /^[a-z0-9][a-z0-9._-]{0,39}$/;

export function validMachine(name: string): boolean {
  return MACHINE_NAME.test(name);
}

export interface ComputerEntry {
  machine: string;
  status: ComputerStatus | null;
  /** The live devices that send this computer's sessions, and those that let Lineup drive them. */
  uploaders: Device[];
  runners: Device[];
  sends: boolean;
  drivable: boolean;
}

function live(device: Device): boolean {
  return !device.revoked_at;
}

/** A phone, a tablet, a Mac app or a browser: anything but a computer's script. */
function isApp(device: Device): boolean {
  return device.kind === 'app';
}

/** The computer a script's device belongs to: its machine, else its name. */
export function machineOf(device: Device): string {
  return device.machine || device.name;
}

/** The phones and apps still paired: this one first, then by last seen. */
export function appDevices(devices: Device[]): Device[] {
  const seen = (device: Device) => Date.parse(device.last_seen_at ?? device.created_at) || 0;
  return devices
    .filter((device) => live(device) && isApp(device))
    .sort((a, b) => Number(!!b.is_me) - Number(!!a.is_me) || seen(b) - seen(a));
}

/**
 * One entry per computer: the status's computers first, in their order, then the computers only the
 * devices know, by name. Without the device list (`null`, an older hub or a failure), what runs
 * there reads from the versions the computer reported.
 */
export function computerEntries(statuses: ComputerStatus[], devices: Device[] | null): ComputerEntry[] {
  const scripts = (devices ?? []).filter((device) => live(device) && !isApp(device));
  const machines = statuses.map((status) => status.machine);
  const extra = [...new Set(scripts.map(machineOf))].filter((machine) => !machines.includes(machine)).sort();
  return [...machines, ...extra].map((machine) => {
    const status = statuses.find((entry) => entry.machine === machine) ?? null;
    const mine = scripts.filter((device) => machineOf(device) === machine);
    const uploaders = mine.filter((device) => device.kind !== 'runner');
    const runners = mine.filter((device) => device.kind === 'runner');
    return {
      machine,
      status,
      uploaders,
      runners,
      sends: devices ? uploaders.length > 0 : !!status?.uploader_version,
      drivable: devices ? runners.length > 0 : !!status?.runner_version,
    };
  });
}

/** The newest last sign of life among `devices`. */
export function lastSeen(devices: Device[]): Date | null {
  const times = devices.map((device) => Date.parse(device.last_seen_at ?? device.created_at)).filter((time) => !Number.isNaN(time));
  return times.length > 0 ? new Date(Math.max(...times)) : null;
}

/** `9:58` for what is left until `expires`, `null` once it passed. */
export function remaining(expires: Date, now: Date): string | null {
  const seconds = Math.ceil((expires.getTime() - now.getTime()) / 1000);
  if (seconds <= 0) return null;
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
}

/** Each device's last sign of life when the command was shown, to tell a fresh one apart. */
export type Snapshot = ReadonlyMap<string, string | null>;

export function snapshot(devices: Device[] | null): Snapshot {
  return new Map((devices ?? []).map((device) => [device.id, device.last_seen_at]));
}

/**
 * The device that sends `machine`'s sessions, once the command ran there: a new one paired after the
 * command was shown (a minute of clock skew allowed), or one already paired that was seen again
 * since (the command keeps a computer already set up as it is, and checks in).
 */
export function arrivedUploader(devices: Device[], machine: string, before: Snapshot, since: Date): Device | null {
  const floor = since.getTime() - 60_000;
  return (
    devices.find((device) => {
      if (!live(device) || device.kind !== 'uploader' || machineOf(device) !== machine) return false;
      if (!before.has(device.id)) return Date.parse(device.last_seen_at ?? device.created_at) >= floor;
      const was = before.get(device.id);
      return !!device.last_seen_at && device.last_seen_at !== was && Date.parse(device.last_seen_at) >= floor;
    }) ?? null
  );
}
