/**
 * Réglages › Appareils without the screen: one list of every device (a phone or app, a computer, or
 * a computer with the app that runs on it), one computer per machine from the computers' status and
 * the paired devices together, and the arrival of a computer being set up
 * (`POST /computers/setup`, feature `computers_setup`).
 */

import type { Device } from '../../../api/devices';
import type { ComputerStatus } from '../../../api/sessions';
import type { IconName } from '../../../design/Icon';
import { parseInstant } from '../../../shared/format';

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

/** What a device does for Lineup, as the chips of its row say. */
export type Capability = 'app' | 'runs' | 'uploads' | 'awake';

/** One row of the single device list: a phone or an app, a computer, or the two together. */
export interface DeviceRow {
  key: string;
  name: string;
  icon: IconName;
  /** The Lineup app on it: a phone, a tablet, a Mac app or a browser. */
  app: Device | null;
  /** The computer it is (status, scripts), when it is one. */
  computer: ComputerEntry | null;
  capabilities: Capability[];
  seen: Date | null;
}

function iconOf(platform: string | undefined, web = false): IconName {
  if (web) return 'globe';
  if (platform === 'ios') return 'phone';
  if (platform === 'windows' || platform === 'linux') return 'monitor';
  return 'laptop';
}

function time(device: Device): number {
  return Date.parse(device.last_seen_at ?? device.created_at) || 0;
}

/**
 * The app that runs on a computer: a live app whose `machine` is that computer's name, the name
 * the person gave "This computer is" or the Mac app took when it set the Mac up. Never a guess
 * from the device's own name. Two apps claiming one computer: the one seen last.
 */
export function appOn(machine: string, apps: Device[]): Device | null {
  const claiming = apps.filter((device) => device.machine === machine);
  return claiming.reduce<Device | null>((best, device) => (!best || time(device) > time(best) ? device : best), null);
}

/**
 * Every device once: each computer with the app that runs on it when the hub says so (above),
 * each other phone or app by itself; this device first, then by last seen. Without the device
 * list (`null`: an older hub, a failure) it is the computers the status gives.
 */
export function deviceRows(statuses: ComputerStatus[], devices: Device[] | null): DeviceRow[] {
  const apps = devices ? appDevices(devices) : [];
  const taken = new Set<string>();
  const rows: DeviceRow[] = computerEntries(statuses, devices).map((entry) => {
    const app = appOn(entry.machine, apps);
    if (app) taken.add(app.id);
    const scripts = [...entry.uploaders, ...entry.runners];
    const times = [
      entry.status ? parseInstant(entry.status.last_seen_at ?? entry.status.observed_at) : null,
      lastSeen(app ? [...scripts, app] : scripts),
    ].filter((date): date is Date => date !== null);
    const capabilities: Capability[] = [];
    if (app) capabilities.push('app');
    if (entry.drivable) capabilities.push('runs');
    if (entry.sends) capabilities.push('uploads');
    if (entry.status?.awake === 'on') capabilities.push('awake');
    return {
      key: `computer:${entry.machine}`,
      name: entry.machine,
      icon: iconOf(entry.status?.os ?? scripts[0]?.platform ?? app?.platform),
      app,
      computer: entry,
      capabilities,
      seen: times.length > 0 ? new Date(Math.max(...times.map((date) => date.getTime()))) : null,
    };
  });
  for (const app of apps) {
    if (taken.has(app.id)) continue;
    rows.push({
      key: `app:${app.id}`,
      name: app.name,
      icon: iconOf(app.platform, app.client === 'web'),
      app,
      computer: null,
      capabilities: ['app'],
      seen: lastSeen([app]),
    });
  }
  const rank = (row: DeviceRow) => (row.app?.is_me ? Number.POSITIVE_INFINITY : (row.seen?.getTime() ?? 0));
  return rows.sort((a, b) => rank(b) - rank(a));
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
