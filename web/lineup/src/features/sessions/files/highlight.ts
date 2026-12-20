/**
 * A small, line-by-line syntax colouring for the Files view: comments, strings, numbers and the
 * keywords most languages share. It never runs code and never builds HTML: a line becomes a list
 * of `{ text, kind }` the view draws as spans. A string or comment that spans lines is coloured
 * only on its first line, which is good enough for reading.
 */

export type TokenKind = 'comment' | 'string' | 'number' | 'keyword' | 'plain';
export interface Token {
  text: string;
  kind: TokenKind;
}

const HASH = new Set(['py', 'sh', 'bash', 'zsh', 'rb', 'yml', 'yaml', 'toml', 'conf', 'ini', 'cfg', 'r', 'pl', 'dockerfile', 'makefile', 'mk', 'tf', 'gitignore']);
const SLASH = new Set(['js', 'jsx', 'ts', 'tsx', 'mjs', 'cjs', 'go', 'rs', 'java', 'c', 'h', 'cc', 'cpp', 'hpp', 'cs', 'swift', 'kt', 'kts', 'php', 'scala', 'dart', 'css', 'scss', 'less', 'json5', 'proto']);
const DASH = new Set(['sql', 'lua', 'hs', 'elm']);

const KEYWORDS = new Set(
  (
    'as async await break case catch class const continue def default defer del do elif else enum except export extends ' +
    'false final finally fn for from func function go if implements import in interface is lambda let match mod ' +
    'new nil none null of override package pass private protected pub public raise return self static struct super switch ' +
    'this throw trait true try type typeof use var void where while with yield'
  ).split(' '),
);

/** How many lines are coloured: a long file keeps its first lines coloured and the rest plain. */
export const HIGHLIGHT_LINES = 2000;

export function extensionOf(path: string): string {
  const name = path.slice(path.lastIndexOf('/') + 1).toLowerCase();
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(dot + 1) : name.replace(/^\./, '');
}

function commentMarker(ext: string): string | null {
  if (HASH.has(ext)) return '#';
  if (SLASH.has(ext)) return '//';
  if (DASH.has(ext)) return '--';
  return null;
}

const STRING = /^(?:"(?:[^"\\]|\\.)*"?|'(?:[^'\\]|\\.)*'?|`(?:[^`\\]|\\.)*`?)/;
const NUMBER = /^\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?\b|^0[xX][0-9a-fA-F_]+\b/;
const WORD = /^[A-Za-z_$][\w$]*/;

export function tokenize(line: string, ext: string): Token[] {
  const marker = commentMarker(ext);
  const out: Token[] = [];
  let plain = '';
  const flush = () => {
    if (plain) out.push({ text: plain, kind: 'plain' });
    plain = '';
  };
  let i = 0;
  while (i < line.length) {
    const rest = line.slice(i);
    if (marker && rest.startsWith(marker)) {
      flush();
      out.push({ text: rest, kind: 'comment' });
      return out;
    }
    const string = STRING.exec(rest);
    if (string) {
      flush();
      out.push({ text: string[0], kind: 'string' });
      i += string[0].length;
      continue;
    }
    const word = WORD.exec(rest);
    if (word) {
      if (KEYWORDS.has(word[0])) {
        flush();
        out.push({ text: word[0], kind: 'keyword' });
      } else {
        plain += word[0];
      }
      i += word[0].length;
      continue;
    }
    const number = NUMBER.exec(rest);
    if (number) {
      flush();
      out.push({ text: number[0], kind: 'number' });
      i += number[0].length;
      continue;
    }
    plain += line[i];
    i += 1;
  }
  flush();
  return out;
}
