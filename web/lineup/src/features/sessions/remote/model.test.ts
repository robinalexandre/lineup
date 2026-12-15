import { beforeEach, describe, expect, it } from 'vitest';
import { HubError } from '../../../api/errors';
import { readActivity, readCommand, readPrompt, readSessionRights, readStatus, startingMode, type PromptQuestion } from '../../../api/sessionsRemote';
import { inEnglish } from '../../../test/english';
import {
  answersOf,
  base64Of,
  commandStateText,
  defaultDecision,
  imageProblem,
  liveView,
  mergeActivity,
  modeLabel,
  offersSessionScope,
  plainBranch,
  remoteErrorText,
  sendBlocker,
  shownCommands,
  sniffImage,
  toggled,
  versionAtLeast,
} from './model';
import { activityPage, commands, permissionPrompt, questionPrompt, remoteStatus, rights, riskyPrompt } from './testFixtures';

beforeEach(() => inEnglish());

describe('reading the hub leniently', () => {
  it('reads the computers and skips what it does not know', () => {
    const status = readStatus({ ...remoteStatus, machines: [...remoteStatus.machines, { enabled: true }, 'nonsense'] });
    expect(status.machines.map((m) => m.machine)).toEqual(['mac', 'windows']);
    expect(status.machines[0]).not.toHaveProperty('later_field');
    expect(status.machines[0]!.repos).toEqual([
      { id: 'widgets', default: true, sparse: [] },
      { id: 'gadgets', default: false, sparse: [] },
    ]);
    const offered = readStatus({ ...remoteStatus, machines: [{ ...remoteStatus.machines[0], repos: [{ id: 'widgets', default: true, sparse: ['web', '', 3] }] }] });
    expect(offered.machines[0]!.repos).toEqual([{ id: 'widgets', default: true, sparse: ['web'] }]);
    expect(readStatus({}).permission_modes).toEqual(['default', 'acceptEdits', 'plan']);
    expect(readStatus({}).queue_hours).toEqual({ default: 48, max: 168 });
  });

  it('starts the mode pickers on auto where the server offers it, on default elsewhere', () => {
    const newer = readStatus({ ...remoteStatus, permission_modes: ['default', 'acceptEdits', 'plan', 'auto'], default_permission_mode: 'auto' });
    expect(startingMode(newer.permission_modes, newer.default_permission_mode)).toBe('auto');
    // An older server: no "auto", no default named.
    const older = readStatus(remoteStatus);
    expect(older.default_permission_mode).toBeNull();
    expect(startingMode(older.permission_modes, older.default_permission_mode)).toBe('default');
    // A default the server does not offer is never picked.
    expect(startingMode(['default', 'plan'], 'auto')).toBe('default');
    expect(startingMode(['plan'], null)).toBe('plan');
    expect(modeLabel('auto')).toBe('Automatic, checked by the agent');
  });

  it('keeps an unknown state readable', () => {
    const command = readCommand({ ...commands[0], state: 'paused_by_a_later_hub', activity: [{ text: 'Reading files' }] });
    expect(command?.state).toBe('unknown');
    expect(commandStateText(command!)).toBe('Unknown state');
    const prompt = readPrompt({ ...permissionPrompt, state: 'pending', decision: 'always' });
    expect(prompt?.decision).toBe('always');
    // A risk of another shape reads as normal; an older hub's prompt offers no "always".
    expect(prompt?.risk).toEqual({ level: 'normal', reasons: [] });
    expect(prompt?.session_rules).toEqual([]);
    expect(prompt?.default_decision).toBeNull();
    expect(readPrompt({ kind: 'permission' })).toBeNull();
  });

  it('reads what #406 adds to a prompt and #418 to a command', () => {
    const prompt = readPrompt({ ...riskyPrompt, risk: { level: 'extreme', reasons: ['x', 3] } })!;
    expect(prompt.risk).toEqual({ level: 'normal', reasons: ['x'] });
    const risky = readPrompt(riskyPrompt)!;
    expect(risky.risk).toEqual({ level: 'high', reasons: ['force push'] });
    expect(risky.session_rules).toEqual(['Bash(git push:*)']);
    expect(risky.session_digest).toBe('a'.repeat(64));
    expect(risky.pushed).toBe(true);
    const command = readCommand({
      ...commands[1],
      now: true,
      attempts: 2,
      attachments: [{ type: 'image', media_type: 'image/png', bytes: 48213 }, 'nonsense'],
    })!;
    expect(command.attachments).toEqual([{ type: 'image', media_type: 'image/png', bytes: 48213 }]);
    expect(command.now).toBe(true);
    expect(command.attempts).toBe(2);
    expect(readCommand(commands[0])).toMatchObject({ attachments: [], now: false, attempts: 1 });
  });

  it('reads the live activity and skips a kind it does not know', () => {
    const page = readActivity(activityPage, 0);
    expect(page.items.map((item) => item.seq)).toEqual([1, 2, 3]);
    expect(page.active).toBe(true);
    expect(readActivity({}, 7)).toEqual({ items: [], last: 7, active: false });
  });

  it('reads the rights, and a session no run reported yet', () => {
    const read = readSessionRights(rights, 'x');
    expect(read.rights?.permissions.map((rule) => rule.kind)).toEqual(['allow', 'ask', 'deny']);
    expect(read.rights?.hooks[1]).toEqual({
      event: 'PermissionRequest',
      matcher: null,
      type: 'command',
      command: 'python3 -I session_remote.py hook',
      source: 'runner',
    });
    expect(readSessionRights({ session_id: 'x', machine: null, command_id: null, reported_at: null, rights: null }, 'x').rights).toBeNull();
  });

  it('reads the repository setup as a status and names, and an older runner as none', () => {
    expect(readSessionRights(rights, 'x').rights?.setup).toBeNull();
    const setup = { file: { status: 'changed', sha256: 'a'.repeat(16), preset: 'web' }, env: ['TOKEN', '', 7], untrusted: false };
    const read = readSessionRights({ ...rights, rights: { ...rights.rights, setup } }, 'x');
    expect(read.rights?.setup).toEqual({ file: { status: 'changed', sha256: 'a'.repeat(16), preset: 'web' }, env: ['TOKEN'], untrusted: false });
    const odd = readSessionRights({ ...rights, rights: { ...rights.rights, setup: { file: { status: 'hacked' } } } }, 'x');
    expect(odd.rights?.setup?.file.status).toBe('none');
  });
});

describe('what the screens say', () => {
  it('says where each message stands', () => {
    const read = commands.map((c) => readCommand(c)!);
    expect(read.map(commandStateText)).toEqual([
      'Waiting · the session is open in a terminal',
      'Running on mac',
      'Done',
      'Expired · the computer didn’t pick it up in time',
    ]);
    expect(commandStateText({ ...read[0]!, held: 'busy' })).toBe('Waiting · another message is running');
    expect(commandStateText({ ...read[1]!, stop_requested: true })).toBe('Stopping…');
    expect(commandStateText({ ...read[1]!, state: 'canceled' })).toBe('Canceled');
    expect(shownCommands([read[2]!, read[0]!, read[3]!], 1).map((c) => c.id)).toEqual([read[0]!.id, read[2]!.id]);
  });

  it('says why a computer cannot take a message, but lets an offline one queue', () => {
    const [mac, windows] = readStatus(remoteStatus).machines;
    expect(sendBlocker(mac!)).toBeNull();
    expect(sendBlocker({ ...mac!, online: false })).toBeNull();
    expect(sendBlocker({ ...mac!, computer: 'off' })).toBe('mac turned it off on its side (session_remote.py on).');
    expect(sendBlocker({ ...windows!, enabled: true })).toBe('No runner paired on windows.');
  });

  it('puts the refusals in plain words', () => {
    const refusal = (code: string, status = 403) => new HubError({ code: 'forbidden', status, detail: code, body: { code } });
    expect(remoteErrorText(refusal('untrusted_pairing'))).toMatch(/^This device was paired with a browser’s code/);
    expect(remoteErrorText(refusal('no_passkey'))).toMatch(/^This browser has no passkey/);
    expect(remoteErrorText(refusal('computer_off', 409))).toBe('The computer turned it off on its side: run session_remote.py on there.');
    expect(remoteErrorText(refusal('no_repo', 409))).toMatch(/allows no folder/);
    expect(remoteErrorText(new HubError({ code: 'invalid', status: 422, detail: 'x', field: 'branch' }))).toBe('A plain branch name, with no space.');
  });

  it('builds one answer per question, and refuses an incomplete one', () => {
    const questions = readPrompt(questionPrompt)!.questions as PromptQuestion[];
    const [format, columns] = questions;
    let picks = { [format!.question]: toggled(format!, undefined, 'CSV') };
    expect(answersOf(questions, picks)).toBeNull();
    picks = { ...picks, [columns!.question]: toggled(columns!, toggled(columns!, undefined, 'Date'), 'Payee') };
    expect(answersOf(questions, picks)).toEqual({ 'Which format?': 'CSV', 'Which columns?': ['Date', 'Payee'] });
    picks = { ...picks, [format!.question]: toggled(format!, picks[format!.question], 'JSON') };
    expect(answersOf(questions, picks)?.['Which format?']).toBe('JSON');
    picks = { ...picks, [columns!.question]: { picked: [], own: 'All of them' } };
    expect(answersOf(questions, picks)?.['Which columns?']).toBe('All of them');
  });

  it('preselects Deny on a risky prompt and offers "always" only with its rules and digest', () => {
    const risky = readPrompt(riskyPrompt)!;
    expect(defaultDecision(risky)).toBe('deny');
    expect(defaultDecision({ ...risky, default_decision: null })).toBe('deny');
    expect(defaultDecision(readPrompt(permissionPrompt)!)).toBe('allow');
    expect(offersSessionScope(risky)).toBe(true);
    expect(offersSessionScope({ ...risky, session_digest: null })).toBe(false);
    expect(offersSessionScope({ ...risky, kind: 'question' })).toBe(false);
    expect(offersSessionScope(readPrompt(permissionPrompt)!)).toBe(false);
  });

  it('says in words why "always" or an image was refused', () => {
    const invalid = (field: string) => new HubError({ code: 'invalid', status: 422, detail: 'x', field });
    expect(remoteErrorText(invalid('session_digest'))).toBe('The request changed meanwhile: look again before allowing.');
    expect(remoteErrorText(invalid('scope'))).toBe('The request changed meanwhile: look again before allowing.');
    expect(remoteErrorText(invalid('attachments[1]'))).toBe('This image was refused: PNG, JPEG, GIF or WebP up to 3.75 MB.');
  });

  it('compares runner versions by their numbers', () => {
    expect(versionAtLeast('1.1', '1.1')).toBe(true);
    expect(versionAtLeast('1.10', '1.9')).toBe(true);
    expect(versionAtLeast('2', '1.1')).toBe(true);
    expect(versionAtLeast('1.0', '1.1')).toBe(false);
    expect(versionAtLeast(null, '1.1')).toBe(false);
  });

  it('reads an image’s type from its own bytes', () => {
    const bytes = (...values: number[]) => new Uint8Array(values);
    const ascii = (text: string) => [...text].map((ch) => ch.charCodeAt(0));
    expect(sniffImage(bytes(0x89, ...ascii('PNG'), 13, 10))).toBe('image/png');
    expect(sniffImage(bytes(0xff, 0xd8, 0xff, 0xe0))).toBe('image/jpeg');
    expect(sniffImage(bytes(...ascii('GIF89a')))).toBe('image/gif');
    expect(sniffImage(bytes(...ascii('RIFF'), 0, 0, 0, 0, ...ascii('WEBP')))).toBe('image/webp');
    expect(sniffImage(bytes(...ascii('<svg ')))).toBeNull();
    const png = bytes(0x89, ...ascii('PNG'));
    expect(imageProblem('a.png', 'image/png', png)).toBeNull();
    expect(imageProblem('a.jpg', 'image/jpeg', png)).toBe('a.jpg isn’t a PNG, JPEG, GIF or WebP image.');
    expect(imageProblem('a.svg', 'image/svg+xml', bytes(...ascii('<svg')))).toBe('a.svg isn’t a PNG, JPEG, GIF or WebP image.');
    const big = new Uint8Array(3_750_001);
    big.set(png);
    expect(imageProblem('big.png', 'image/png', big)).toBe('big.png is over 3.75 MB.');
    expect(base64Of(bytes(...ascii('Hi!')))).toBe('SGkh');
  });

  it('keeps the newest command’s activity, a text replaced under its key', () => {
    const first = readActivity(activityPage, 0).items;
    let items = mergeActivity([], first);
    expect(items.map((item) => item.seq)).toEqual([1, 3]);
    expect(liveView(items)).toEqual({ tools: [first[0]], text: 'All green so far', ended: null });
    const end = { seq: 5, command_id: 'rc_0000000000000002', kind: 'turn_end' as const, tool: null, key: null, text: null, at: null };
    items = mergeActivity(items, [end]);
    expect(liveView(items).ended).toBe('Turn ended');
    expect(liveView(mergeActivity(items, [{ ...end, seq: 6, text: 'Claude Code ended: error_max_turns' }])).ended).toBe(
      'Claude Code ended: error_max_turns',
    );
    const next = { ...first[0]!, seq: 7, command_id: 'rc_0000000000000009', text: 'Reading README.md' };
    expect(mergeActivity(items, [next]).map((item) => item.seq)).toEqual([7]);
  });

  it('checks a branch name as the hub does', () => {
    expect(plainBranch('')).toBe(true);
    expect(plainBranch('feat/export/csv')).toBe(true);
    expect(plainBranch('feat export')).toBe(false);
    expect(plainBranch('-x')).toBe(false);
    expect(plainBranch('a..b')).toBe(false);
  });
});
