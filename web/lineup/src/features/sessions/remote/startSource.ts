/**
 * Starting a session from an issue or a pull request (feature `sessions_from_issue`): what the
 * "Source" field accepts, the branch it proposes and the base it takes. Pure, so it is tested
 * without a screen. The hub and the runner check every value again.
 */

import type { Issue, PullRequest } from '../../../api/dev';
import type { StartBaseInput, StartSourceInput } from '../../../api/sessionsRemote';

export interface ParsedSource {
  kind: 'issue' | 'pr';
  number: number;
  host?: 'github' | 'gitlab';
  /** `owner/name` when the address says it. */
  slug?: string;
}

const URL_PATTERNS: { re: RegExp; kind: 'issue' | 'pr'; host: 'github' | 'gitlab' }[] = [
  { re: /^\/(.+?)\/-\/issues\/(\d+)\/?$/, kind: 'issue', host: 'gitlab' },
  { re: /^\/(.+?)\/-\/merge_requests\/(\d+)\/?$/, kind: 'pr', host: 'gitlab' },
  { re: /^\/([^/]+\/[^/]+)\/issues\/(\d+)\/?$/, kind: 'issue', host: 'github' },
  { re: /^\/([^/]+\/[^/]+)\/pull\/(\d+)\/?$/, kind: 'pr', host: 'github' },
];

/**
 * `#123` or `123` (the kind is not known: the caller looks it up among the followed items),
 * or the address of a GitHub or GitLab issue, pull request or merge request.
 */
export function parseSource(input: string): (ParsedSource & { known: boolean }) | null {
  const text = input.trim();
  const bare = /^#?(\d{1,9})$/.exec(text);
  if (bare) return { kind: 'issue', number: Number(bare[1]), known: false };
  let url: URL;
  try {
    url = new URL(text);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:') return null;
  const host = hostOf(text);
  for (const pattern of URL_PATTERNS) {
    const found = pattern.re.exec(url.pathname);
    if (!found || host !== pattern.host) continue;
    const number = Number(found[2]);
    if (!(number > 0)) return null;
    return { kind: pattern.kind, number, host, slug: found[1] ?? '', known: true };
  }
  return null;
}

/** The host of an issue's or a pull request's address. */
export function hostOf(url: string): 'github' | 'gitlab' | undefined {
  try {
    const name = new URL(url).hostname;
    return name === 'github.com' ? 'github' : name.includes('gitlab') ? 'gitlab' : undefined;
  } catch {
    return undefined;
  }
}

const TYPES = ['feat', 'fix', 'docs', 'chore', 'refactor', 'test', 'perf', 'build', 'ci', 'style'];

/** `Fix the CSV export!` -> `fix-the-csv-export`, at most `max` characters, never ending on a dash. */
export function slug(text: string, max = 40): string {
  const plain = text
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '');
  return plain.slice(0, max).replace(/-+$/g, '');
}

/**
 * The branch proposed for an issue: `fix/123-short-title`, the type taken from a
 * conventional title (`feat(export): …`) and `fix` otherwise. The user edits it.
 */
export function proposeBranch(number: number, title: string, key?: string): string {
  const typed = /^([a-z]+)(\([^)]*\))?!?:\s*(.*)$/i.exec(title.trim());
  const type = typed && TYPES.includes((typed[1] ?? '').toLowerCase()) ? (typed[1] ?? '').toLowerCase() : 'fix';
  const words = slug(typed && TYPES.includes(type) ? (typed[3] ?? '') : title);
  // A tracker's issue is named by its key (ENG-12), as its own branch names usually are.
  const name = key ? slug(key, 40) || String(number) : String(number);
  return words ? `${type}/${name}-${words}` : `${type}/${name}`;
}

export type BaseKind = 'default' | 'branch' | 'commit';

/** The base the picker holds; null when it asks for something the runner would refuse. */
export function baseInput(kind: BaseKind, ref: string): StartBaseInput | null {
  const text = ref.trim();
  if (kind === 'default') return { kind };
  if (kind === 'commit') return /^[0-9a-f]{7,64}$/.test(text) ? { kind, ref: text } : null;
  return /^[A-Za-z0-9_][A-Za-z0-9._/-]{0,199}$/.test(text) && !text.includes('..') && !text.includes('//') && !text.endsWith('/')
    ? { kind, ref: text }
    : null;
}

/** What the sheet starts from, as the hub takes it; a pull request names its head branch. */
export function sourceInput(
  item: {
    kind: 'issue' | 'pr';
    number: number;
    url: string;
    title: string;
    head?: string;
    baseRepo?: string;
    headRepo?: string;
  },
): StartSourceInput | null {
  const host = hostOf(item.url);
  if (item.kind === 'pr' && (!host || !item.head)) return null;
  return {
    kind: item.kind,
    number: item.number,
    url: item.url,
    title: item.title,
    ...(host ? { host } : {}),
    ...(item.kind === 'pr' && item.head ? { head: item.head } : {}),
    ...(item.kind === 'pr' && item.headRepo && item.baseRepo
      ? { head_repo: item.headRepo, base_repo: item.baseRepo }
      : {}),
  };
}

export function fromIssue(issue: Issue): StartSourceInput {
  return sourceInput({ kind: 'issue', number: issue.number, url: issue.url, title: issue.title }) as StartSourceInput;
}

export function fromPullRequest(pr: PullRequest): StartSourceInput | null {
  return sourceInput({ kind: 'pr', number: pr.number, url: pr.url, title: pr.title, head: pr.source });
}

/** The followed item a `#123` means: the issue of that number, else the pull request. */
export function findFollowed(
  parsed: ParsedSource,
  issues: Issue[],
  prs: PullRequest[],
): StartSourceInput | null {
  const issue = issues.find((i) => i.number === parsed.number && (!parsed.slug || `${i.owner}/${i.repo}` === parsed.slug));
  const pr = prs.find((p) => p.number === parsed.number && (!parsed.slug || p.url.includes(`/${parsed.slug}/`)));
  if (parsed.kind === 'issue' && issue) return fromIssue(issue);
  if (parsed.kind === 'pr' && pr) return fromPullRequest(pr);
  // A bare `#123` names no kind: the issue first, then the pull request.
  if (!parsed.slug && issue) return fromIssue(issue);
  if (!parsed.slug && pr) return fromPullRequest(pr);
  return null;
}
