import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { Markdown, parseBlocks, safeUrl } from './markdown';

const options = (webLinks = true) => ({
  webLinks,
  wikilink: (name: string, label: string, key: string) => (
    <button key={key} type="button" data-name={name}>
      {label}
    </button>
  ),
});

describe('markdown', () => {
  it('reads headings, lists, quotes, code and paragraphs', () => {
    const blocks = parseBlocks('# Title\n\nOne line\nsame paragraph\n\n- a\n- b\n\n1. first\n\n> quoted\n\n```\ncode <b>\n```\n\n---');
    expect(blocks.map((b) => b.kind)).toEqual(['heading', 'paragraph', 'list', 'list', 'quote', 'code', 'rule']);
    expect(blocks[1]).toEqual({ kind: 'paragraph', text: 'One line same paragraph' });
  });

  it('renders wikilinks through the caller, with their alias', () => {
    render(<Markdown source="See [[acme-rollback]] and [[acme-old-runbook|the old one]]." options={options()} />);
    expect(screen.getByRole('button', { name: 'acme-rollback' })).toHaveAttribute('data-name', 'acme-rollback');
    expect(screen.getByRole('button', { name: 'the old one' })).toHaveAttribute('data-name', 'acme-old-runbook');
  });

  it('gives an image its words, and never fetches it', () => {
    const { container } = render(
      <Markdown source="Before ![The deploy board](media/board.png) after ![](https://example.com/pixel.png)." options={options()} />,
    );
    expect(container.textContent).toBe('Before The deploy board after .');
    expect(container.querySelector('img, a')).toBeNull();
  });

  it('never renders HTML, and links only to the web', () => {
    const { container } = render(
      <Markdown
        source={'<img src=x onerror=alert(1)> **bold** [bad](javascript:alert(1)) [good](https://example.com) `<i>`'}
        options={options()}
      />,
    );
    expect(container.querySelector('img')).toBeNull();
    expect(container.querySelector('i')).toBeNull();
    expect(container.textContent).toContain('<img src=x onerror=alert(1)>');
    expect(container.querySelector('strong')?.textContent).toBe('bold');
    const links = [...container.querySelectorAll('a')];
    expect(links.map((a) => a.getAttribute('href'))).toEqual(['https://example.com/']);
    expect(links[0]).toHaveAttribute('rel', 'noopener noreferrer');
    expect(safeUrl('javascript:alert(1)')).toBeNull();
    expect(safeUrl('/relative')).toBeNull();
  });

  it('turns web links off for a third-party fiche', () => {
    const { container } = render(<Markdown source="[site](https://example.com) and https://example.org" options={options(false)} />);
    expect(container.querySelector('a')).toBeNull();
    expect(container.textContent).toBe('site and https://example.org');
  });
});
