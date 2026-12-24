/**
 * A fiche's body as safe markdown (DESIGN §7.12.7): parsed into React elements, never into
 * HTML, so nothing in a note can run or style the page. Headings, paragraphs, lists, quotes,
 * code, rules, emphasis, inline code, images as their words (the card shows a fiche's own
 * pictures, and never fetches one from the web), web links (http, https and mailto only; off for a
 * third-party fiche) and `[[name]]` / `[[name|alias]]` wikilinks, which the caller renders.
 */

import { Fragment, type ReactNode } from 'react';

export interface MarkdownOptions {
  wikilink: (name: string, label: string, key: string) => ReactNode;
  /** False for a third-party fiche: web links show as plain text. */
  webLinks: boolean;
}

type Block =
  | { kind: 'heading'; level: number; text: string }
  | { kind: 'paragraph'; text: string }
  | { kind: 'code'; text: string }
  | { kind: 'quote'; text: string }
  | { kind: 'list'; ordered: boolean; items: string[] }
  | { kind: 'rule' };

export function parseBlocks(source: string): Block[] {
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  const blocks: Block[] = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i]!;
    if (/^\s*$/.test(line)) {
      i += 1;
      continue;
    }
    const fence = /^\s*(```|~~~)/.exec(line);
    if (fence) {
      const body: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i]!.trimStart().startsWith(fence[1]!)) body.push(lines[i++]!);
      i += 1;
      blocks.push({ kind: 'code', text: body.join('\n') });
      continue;
    }
    const heading = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(line);
    if (heading) {
      blocks.push({ kind: 'heading', level: heading[1]!.length, text: heading[2]! });
      i += 1;
      continue;
    }
    if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(line)) {
      blocks.push({ kind: 'rule' });
      i += 1;
      continue;
    }
    if (/^\s*>/.test(line)) {
      const body: string[] = [];
      while (i < lines.length && /^\s*>/.test(lines[i]!)) body.push(lines[i++]!.replace(/^\s*>\s?/, ''));
      blocks.push({ kind: 'quote', text: body.join(' ') });
      continue;
    }
    const bullet = /^\s*([-*+]|\d+[.)])\s+/.exec(line);
    if (bullet) {
      const ordered = /\d/.test(bullet[1]!);
      const items: string[] = [];
      while (i < lines.length) {
        const item = /^\s*([-*+]|\d+[.)])\s+(.*)$/.exec(lines[i]!);
        if (item && /\d/.test(item[1]!) === ordered) {
          items.push(item[2]!);
          i += 1;
        } else if (items.length > 0 && /^\s{2,}\S/.test(lines[i]!)) {
          items[items.length - 1] += ` ${lines[i]!.trim()}`;
          i += 1;
        } else break;
      }
      blocks.push({ kind: 'list', ordered, items });
      continue;
    }
    const body: string[] = [];
    while (
      i < lines.length &&
      !/^\s*$/.test(lines[i]!) &&
      !/^(#{1,6})\s/.test(lines[i]!) &&
      !/^\s*(```|~~~|>)/.test(lines[i]!) &&
      !/^\s*([-*+]|\d+[.)])\s+/.test(lines[i]!)
    ) {
      body.push(lines[i++]!.trim());
    }
    blocks.push({ kind: 'paragraph', text: body.join(' ') });
  }
  return blocks;
}

const INLINE =
  /(`+)([^`]+?)\1|\[\[([^\]|\n]+)(?:\|([^\]\n]+))?\]\]|\*\*(.+?)\*\*|__(.+?)__|\*(\S(?:.*?\S)?)\*|(?<![\w])_(\S(?:.*?\S)?)_(?![\w])|\[([^\]\n]+)\]\(([^)\s]+)\)|<((?:https?:\/\/|mailto:)[^>\s]+)>|(https?:\/\/[^\s<>()]+[^\s<>().,;:!?'"»])|!\[([^\]\n]*)\]\([^)\n]*\)/g;

/** The URL when it is a web or mail link, else null (no `javascript:`, no relative paths). */
export function safeUrl(url: string): string | null {
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:' || parsed.protocol === 'http:' || parsed.protocol === 'mailto:' ? parsed.href : null;
  } catch {
    return null;
  }
}

export function renderInline(text: string, options: MarkdownOptions, prefix = 'i'): ReactNode[] {
  const out: ReactNode[] = [];
  let last = 0;
  let n = 0;
  const link = (href: string, label: ReactNode, key: string) => {
    const url = options.webLinks ? safeUrl(href) : null;
    return url ? (
      <a key={key} href={url} target="_blank" rel="noopener noreferrer" className="kmd__link">
        {label}
      </a>
    ) : (
      <Fragment key={key}>{label}</Fragment>
    );
  };
  for (const match of text.matchAll(INLINE)) {
    const index = match.index ?? 0;
    if (index > last) out.push(text.slice(last, index));
    const key = `${prefix}-${n++}`;
    const [, , code, wikiName, wikiAlias, bold, bold2, italic, italic2, linkText, linkUrl, angle, bare, image] = match;
    if (code !== undefined) out.push(<code key={key}>{code}</code>);
    else if (wikiName !== undefined) out.push(options.wikilink(wikiName.trim(), (wikiAlias ?? wikiName).trim(), key));
    else if (bold !== undefined || bold2 !== undefined)
      out.push(<strong key={key}>{renderInline(bold ?? bold2 ?? '', options, key)}</strong>);
    else if (italic !== undefined || italic2 !== undefined)
      out.push(<em key={key}>{renderInline(italic ?? italic2 ?? '', options, key)}</em>);
    else if (linkText !== undefined && linkUrl !== undefined) out.push(link(linkUrl, renderInline(linkText, options, key), key));
    else if (angle !== undefined) out.push(link(angle, angle, key));
    else if (bare !== undefined) out.push(link(bare, bare, key));
    else if (image) out.push(<em key={key}>{image}</em>);
    last = index + match[0].length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}

export function Markdown({ source, options }: { source: string; options: MarkdownOptions }) {
  const blocks = parseBlocks(source);
  return (
    <div className="kmd" data-hub-content>
      {blocks.map((block, i) => {
        const key = `b${i}`;
        switch (block.kind) {
          case 'heading': {
            const level = Math.min(block.level + 2, 6);
            const Tag = `h${level}` as 'h3' | 'h4' | 'h5' | 'h6';
            return <Tag key={key}>{renderInline(block.text, options, key)}</Tag>;
          }
          case 'paragraph':
            return <p key={key}>{renderInline(block.text, options, key)}</p>;
          case 'code':
            return (
              <pre key={key}>
                <code>{block.text}</code>
              </pre>
            );
          case 'quote':
            return <blockquote key={key}>{renderInline(block.text, options, key)}</blockquote>;
          case 'list': {
            const items = block.items.map((item, j) => <li key={j}>{renderInline(item, options, `${key}-${j}`)}</li>);
            return block.ordered ? <ol key={key}>{items}</ol> : <ul key={key}>{items}</ul>;
          }
          case 'rule':
            return <hr key={key} />;
        }
      })}
    </div>
  );
}
