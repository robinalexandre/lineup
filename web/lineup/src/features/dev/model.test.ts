import { describe, expect, it } from 'vitest';
import type { PullRequest } from '../../api/dev';
import { clone } from '../../test/fixtures';
import { formatDuration } from './copy';
import {
  attentionReason,
  changeLine,
  ciSummary,
  hostActionsAllowed,
  machineLine,
  prContext,
  prSections,
  primaryAction,
  prSection,
  readsJob,
  waitingPhrase,
} from './model';
import { devFixtures } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const pr = (id: string): PullRequest => clone(devFixtures.dev.prs.find((item) => item.id === id)!);

describe('the PR list model', () => {
  it('keeps a PR with changes asked from us out of the approved ones', () => {
    const asked = { ...pr(devFixtures.dev.prs[0]!.id), attention: false, parked: null, reviewed: true, status: 'open' as const };
    expect(prSection({ ...asked, waiting_code: 'changes_from_us' })).toBe('others');
    expect(prSection({ ...asked, waiting_code: 'merge' })).toBe('ready');
  });

  it('sorts the PRs into the sections of DESIGN §6.2, in order', () => {
    const sections = prSections(devFixtures.dev);
    expect(sections.map((s) => [s.id, s.count])).toEqual([
      ['attention', 4],
      ['review', 2],
      ['others', 4],
      ['ready', 2],
      ['parked', 1],
      ['recent', 3],
    ]);
    expect(sections.find((s) => s.id === 'ready')?.mergeable).toBe(2);
    // Rows are grouped by repo, in the server's order.
    expect(sections[0]!.groups.map((g) => [g.repo, g.items.map((i) => i.number)])).toEqual([
      ['shop-api', [77, 79, 80]],
      ['widgets', [412]],
    ]);
  });

  it('filters by host, repo and unread', () => {
    const ado = prSections(devFixtures.dev, { host: 'ado', repo: null, unreadOnly: false });
    expect(ado.flatMap((s) => s.groups.map((g) => g.repo))).toEqual(['shop-api', 'shop-api', 'shop-api', 'shop-api']);
    const unread = prSections(devFixtures.dev, { host: null, repo: null, unreadOnly: true });
    expect(unread.map((s) => s.id)).toEqual(['attention', 'review', 'recent']);
  });

  it('says what each PR waits for, in French', () => {
    expect(waitingPhrase(pr('widgets-412-117f2240'))).toBe('CI à réparer');
    expect(waitingPhrase(pr('widgets-413-dd18ed08'))).toBe('Attend la fusion de #412');
    expect(waitingPhrase(pr('widgets-433-f14854f9'))).toBe('Prête à fusionner');
    const unknown = { ...pr('widgets-431-5f4f267c'), waiting_code: 'something_new', waiting: 'a new thing' };
    expect(waitingPhrase(unknown)).toBe('a new thing');
  });

  it('names a human comment as the reason when the waiting phrase does not say it', () => {
    const search = pr('shop-api-79-4c67ba3c');
    expect(attentionReason(search)).toBe('Commentaire de Jane Doe');
    expect(prContext(search, NOW).map((p) => p.text)).toEqual([
      '#79',
      'Commentaire de Jane Doe',
      'En attente de revue, puis CI à relancer',
    ]);
    expect(prContext(pr('widgets-412-117f2240'), NOW).map((p) => p.text)).toEqual(['#412', 'CI à réparer', '1 approbation']);
    expect(prContext(pr('widgets-420-ad4b837e'), NOW).map((p) => p.text)).toContain('masquée jusqu’au prochain changement');
  });

  it('sums the CI up', () => {
    expect(ciSummary(pr('widgets-412-117f2240'))).toBe('CI échouée');
    expect(ciSummary(pr('shop-api-77-4dfef293'))).toBe('CI échouée · 1 optionnelle échouée');
    expect(ciSummary(pr('widgets-413-dd18ed08'))).toBe('Pas de CI');
  });
});

describe('checks', () => {
  it('reads the job of a GitHub Actions check of the PR’s own repo only', () => {
    const widgets = pr('widgets-412-117f2240');
    expect(readsJob(widgets, widgets.checks[0]!)).toBe(true);
    expect(readsJob(widgets, { ...widgets.checks[0]!, link: 'https://github.com/other/repo/actions/runs/1/job/11' })).toBe(false);
    expect(readsJob(widgets, { ...widgets.checks[0]!, link: 'https://github.com/acme/widgets/actions/runs/1/job/11?x=1' })).toBe(
      false,
    );
    expect(readsJob(widgets, { ...widgets.checks[0]!, link: null })).toBe(false);
    const ado = pr('shop-api-77-4dfef293');
    expect(readsJob(ado, ado.checks[0]!)).toBe(false);
  });

  it('turns pr-watch’s machine lines into French, links dropped', () => {
    expect(machineLine('build passed -> failed https://github.com/acme/widgets/actions/runs/1/job/11')).toBe(
      'build réussi → échoué',
    );
  });

  it('formats durations as HubCore does', () => {
    expect(formatDuration(42)).toBe('42 s');
    expect(formatDuration(252)).toBe('4 min 12');
    expect(formatDuration(3900)).toBe('1 h 05');
  });
});

describe('change lines', () => {
  it('quotes someone else’s words as plain text, without live links', () => {
    const line = changeLine({
      kind: 'comment',
      text: 'new comment by bob: see https://evil.example/x',
      author: 'bob',
      bot: false,
      file: null,
      excerpt: 'see https://evil.example/x now',
    });
    expect(line.headline).toBe('bob');
    expect(line.quote).toBe('see now');
  });

  it('elides "de" before a vowel and tells an issue’s labels', () => {
    expect(changeLine({ kind: 'comment', text: '', author: 'erin', bot: false, file: null, excerpt: null }, [], true).headline).toBe(
      'nouveau commentaire d’erin',
    );
    expect(changeLine({ kind: 'status', text: 'labeled wontfix', author: null, bot: false, file: null, excerpt: null }, [], true)).toMatchObject({
      headline: 'étiquette wontfix',
      tellsState: false,
    });
  });
});

describe('Azure DevOps rules', () => {
  it('never offers host actions on a Azure DevOps PR', () => {
    const ado = pr('shop-api-77-4dfef293');
    expect(hostActionsAllowed({ ...ado, host_actions: true })).toBe(false);
    expect(primaryAction({ ...ado, host_actions: true, can_merge: true })).toBe('open');
  });

  it('puts the state’s action first on GitHub', () => {
    expect(primaryAction(pr('widgets-433-f14854f9'))).toBe('merge');
    expect(primaryAction(pr('widgets-412-117f2240'))).toBe('acknowledge');
    expect(primaryAction(pr('widgets-431-5f4f267c'))).toBe('open');
    expect(primaryAction({ ...pr('widgets-431-5f4f267c'), note: 'review requested' })).toBe('approve');
    expect(primaryAction({ ...pr('widgets-433-f14854f9'), host_actions: false })).toBe('open');
  });
});
