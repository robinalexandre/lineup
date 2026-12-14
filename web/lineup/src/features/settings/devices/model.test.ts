/** Réglages › Appareils without the screen: grouping per computer and a computer's arrival. */

import { describe, expect, it } from 'vitest';
import type { Device } from '../../../api/devices';
import { appDevices, arrivedUploader, computerEntries, remaining, snapshot, validMachine } from './model';

const SINCE = new Date('2026-12-13T10:00:00Z');
const at = (minutes: number) => new Date(SINCE.getTime() + minutes * 60_000).toISOString();

function device(id: string, kind: string, extra: Partial<Device> = {}): Device {
  return {
    id,
    name: id,
    kind,
    platform: 'macos',
    machine: null,
    app_version: null,
    created_at: at(-600),
    last_seen_at: at(-5),
    revoked_at: null,
    paired_by: 'agent',
    ...extra,
  };
}

describe('computerEntries', () => {
  it('groups a computer’s devices once, by machine, else by name, and leaves the apps and the revoked out', () => {
    const entries = computerEntries(
      [],
      [
        device('a', 'app', { machine: 'mac' }),
        device('u', 'uploader', { machine: 'mac' }),
        device('r', 'runner', { machine: 'mac' }),
        device('old', 'uploader', { name: 'tower' }),
        device('gone', 'runner', { machine: 'pc', revoked_at: at(-1) }),
      ],
    );
    expect(entries.map((entry) => [entry.machine, entry.sends, entry.drivable])).toEqual([
      ['mac', true, true],
      ['tower', true, false],
    ]);
  });

  it('reads what runs from the versions without the device list', () => {
    const status = { machine: 'mac', uploader_version: '1.7', runner_version: null } as never;
    expect(computerEntries([status], null)[0]).toMatchObject({ sends: true, drivable: false });
  });
});

describe('appDevices', () => {
  it('puts this device first, then the last seen', () => {
    const list = appDevices([
      device('old', 'app', { last_seen_at: at(-60) }),
      device('new', 'app', { last_seen_at: at(-1) }),
      device('me', 'app', { last_seen_at: at(-120), is_me: true }),
      device('up', 'uploader'),
    ]);
    expect(list.map((entry) => entry.id)).toEqual(['me', 'new', 'old']);
  });
});

describe('arrivedUploader', () => {
  const existing = device('u', 'uploader', { machine: 'mac', last_seen_at: at(-0.5) });
  const before = snapshot([existing]);

  it('takes a new device paired after the command was shown', () => {
    const fresh = device('n', 'uploader', { machine: 'laptop', created_at: at(1), last_seen_at: at(1) });
    expect(arrivedUploader([existing, fresh], 'laptop', before, SINCE)?.id).toBe('n');
  });

  it('waits for a device already paired to check in again', () => {
    expect(arrivedUploader([existing], 'mac', before, SINCE)).toBeNull();
    expect(arrivedUploader([{ ...existing, last_seen_at: at(1) }], 'mac', before, SINCE)?.id).toBe('u');
  });

  it('ignores another computer, a runner, an old device and a revoked one', () => {
    const devices = [
      device('o', 'uploader', { machine: 'other', created_at: at(1) }),
      device('r', 'runner', { machine: 'mac', created_at: at(1) }),
      device('v', 'uploader', { machine: 'mac', created_at: at(1), revoked_at: at(2) }),
      device('p', 'uploader', { machine: 'mac', created_at: at(-10), last_seen_at: at(-10) }),
    ];
    expect(arrivedUploader(devices, 'mac', snapshot([]), SINCE)).toBeNull();
  });
});

describe('small rules', () => {
  it('keeps the hub’s rule for a computer’s name', () => {
    expect(['mac', 'work-laptop', 'pc.2'].every(validMachine)).toBe(true);
    expect(['', 'Mac', '-mac', 'a b', 'x'.repeat(41)].some(validMachine)).toBe(false);
  });

  it('counts down, then says nothing once expired', () => {
    expect(remaining(new Date(at(10)), SINCE)).toBe('10:00');
    expect(remaining(new Date(at(0)), SINCE)).toBeNull();
  });
});
