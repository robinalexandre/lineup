/**
 * What Edge and Chrome need to offer "Install as app" (Lighthouse's installability rules):
 * a manifest with a name, a start URL inside its scope, a standalone display, and 192 and
 * 512 px PNG icons that exist at those sizes; a service worker with a fetch handler.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Tests run from web/lineup (vitest's root).
const read = (path: string) => readFileSync(join(process.cwd(), path));

interface ManifestIcon {
  src: string;
  sizes: string;
  type: string;
  purpose?: string;
}

const manifest = JSON.parse(read('public/manifest.webmanifest').toString('utf8')) as {
  id: string;
  name: string;
  short_name: string;
  start_url: string;
  scope: string;
  display: string;
  theme_color: string;
  background_color: string;
  icons: ManifestIcon[];
};

function pngSize(bytes: Buffer): [number, number] {
  expect(bytes.subarray(1, 4).toString('ascii')).toBe('PNG');
  return [bytes.readUInt32BE(16), bytes.readUInt32BE(20)];
}

describe('PWA', () => {
  it('has the manifest fields installability needs', () => {
    expect(manifest.name).toBe('Lineup');
    expect(manifest.short_name).toBe('Lineup');
    expect(manifest.display).toBe('standalone');
    expect(manifest.start_url).toBe('/lineup/');
    expect(manifest.scope).toBe('/lineup/');
    expect(manifest.id).toBe('/lineup/');
    expect(manifest.start_url.startsWith(manifest.scope)).toBe(true);
    expect(manifest.theme_color).toMatch(/^#[0-9A-Fa-f]{6}$/);
    expect(manifest.background_color).toMatch(/^#[0-9A-Fa-f]{6}$/);
  });

  it('has 192 and 512 px PNG icons, and a maskable one, at their stated sizes', () => {
    const sizes = new Set<string>();
    for (const icon of manifest.icons) {
      expect(icon.type).toBe('image/png');
      const [width, height] = pngSize(read(`public/${icon.src}`));
      expect(`${width}x${height}`).toBe(icon.sizes);
      sizes.add(icon.sizes);
    }
    expect(sizes).toContain('192x192');
    expect(sizes).toContain('512x512');
    expect(manifest.icons.some((icon) => icon.purpose === 'maskable')).toBe(true);
  });

  it('links the manifest and the icons from the page', () => {
    const html = read('index.html').toString('utf8');
    expect(html).toContain('<link rel="manifest" href="/lineup/manifest.webmanifest"');
    expect(html).toContain('name="theme-color"');
    expect(html).toContain('lang="fr"');
    // The CSP forbids inline scripts and styles: the page has none.
    expect(html).not.toMatch(/<script>(?!\s*<\/script>)/);
    expect(html).not.toContain('<style');
  });

  it('has a service worker with a fetch handler that keeps the API out of the shell cache', () => {
    const sw = read('sw/sw.js').toString('utf8');
    expect(sw).toContain("addEventListener('fetch'");
    expect(sw).toContain('__LINEUP_PRECACHE__');
    expect(sw).toContain("const API_CACHE = 'lineup-api'");
    expect(sw).toContain('/hub/v1/devices/pair');
  });

  it('leaves the live chat stream to the page, and still handles the other reads', () => {
    const listeners = new Map<string, (event: unknown) => void>();
    const worker = {
      registration: { scope: 'https://hub.example.com/lineup/' },
      location: { origin: 'https://hub.example.com' },
      addEventListener: (name: string, listener: (event: unknown) => void) => listeners.set(name, listener),
    };
    const source = read('sw/sw.js').toString('utf8').replace('__LINEUP_PRECACHE__', '[]');
    new Function('self', 'fetch', 'caches', source)(
      worker,
      () => Promise.resolve(new Response('{}', { status: 404 })),
      {},
    );
    const handles = (path: string, accept: string) => {
      let handled = false;
      listeners.get('fetch')!({
        request: { method: 'GET', mode: 'cors', url: `https://hub.example.com${path}`, headers: new Headers({ Accept: accept }) },
        respondWith: () => (handled = true),
      });
      return handled;
    };
    expect(handles('/hub/v1/chat/messages', 'application/json')).toBe(true);
    expect(handles('/hub/v1/chat/events', 'text/event-stream')).toBe(false);
  });

  it('keeps a picture of a fiche for later, never a video', async () => {
    const listeners = new Map<string, (event: unknown) => void>();
    const kept: string[] = [];
    const worker = {
      registration: { scope: 'https://hub.example.com/lineup/' },
      location: { origin: 'https://hub.example.com' },
      addEventListener: (name: string, listener: (event: unknown) => void) => listeners.set(name, listener),
    };
    const source = read('sw/sw.js').toString('utf8').replace('__LINEUP_PRECACHE__', '[]');
    new Function('self', 'fetch', 'caches', source)(
      worker,
      (request: { url: string }) =>
        Promise.resolve(new Response('x', { headers: { 'Content-Type': request.url.endsWith('/0') ? 'image/png' : 'video/mp4' } })),
      { open: () => Promise.resolve({ put: (url: string) => Promise.resolve(void kept.push(url)) }) },
    );
    const ask = async (n: number) => {
      let answer: Promise<Response> | undefined;
      listeners.get('fetch')!({
        request: { method: 'GET', mode: 'cors', url: `https://hub.example.com/hub/v1/kb/notes/plan/media/${n}`, headers: new Headers() },
        respondWith: (response: Promise<Response>) => (answer = response),
      });
      expect((await answer!).status).toBe(200);
    };
    await ask(0);
    await ask(1);
    expect(kept).toEqual(['https://hub.example.com/hub/v1/kb/notes/plan/media/0']);
  });
});
