/// <reference types="vitest/config" />
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import react from '@vitejs/plugin-react';
import { defineConfig, type Plugin } from 'vite';

const BASE = '/lineup/';
const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const pkg = JSON.parse(readFileSync(here('./package.json'), 'utf8')) as { version: string };

/**
 * Emits `sw.js` from `sw/sw.js`, with the list of the build's files to precache and a
 * version derived from them: every deploy that changes a file changes the worker's bytes,
 * so the browser installs the new one.
 *
 * It runs last: Vite drops the empty scripts of CSS-only chunks late, and one listed file
 * that is missing keeps the browser from installing the worker at all.
 */
function serviceWorker(): Plugin {
  let files: string[] = [];
  return {
    name: 'lineup-service-worker',
    apply: 'build',
    enforce: 'post',
    writeBundle(_options, bundle) {
      const missing = files.filter((name) => !(name in bundle));
      if (missing.length) this.error(`sw.js lists files the build does not have: ${missing.join(', ')}`);
    },
    generateBundle(_options, bundle) {
      files = Object.keys(bundle)
        .filter((name) => !name.endsWith('.map'))
        .sort();
      const shell = ['./', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/favicon-32.png', ...files];
      const version = createHash('sha256').update(files.join('\n')).digest('hex').slice(0, 12);
      const source = readFileSync(here('./sw/sw.js'), 'utf8')
        .replace('__LINEUP_VERSION__', version)
        .replace('__LINEUP_PRECACHE__', JSON.stringify(shell));
      this.emitFile({ type: 'asset', fileName: 'sw.js', source });
    },
  };
}

export default defineConfig({
  base: BASE,
  plugins: [react(), serviceWorker()],
  define: {
    __APP_VERSION__: JSON.stringify(pkg.version),
  },
  build: {
    outDir: 'dist',
    assetsDir: 'assets',
    sourcemap: false,
    // Everything in files: an inline data URL would need `img-src data:` for scripts too.
    assetsInlineLimit: 0,
  },
  server: {
    port: 5173,
    strictPort: true,
    proxy: {
      '/hub/v1': {
        target: process.env.LINEUP_HUB_URL ?? 'http://127.0.0.1:8000',
        changeOrigin: true,
        secure: true,
      },
    },
  },
  preview: {
    port: 4173,
    strictPort: true,
  },
  test: {
    environment: 'jsdom',
    globals: true,
    setupFiles: ['./src/test/setup.ts'],
    css: false,
    restoreMocks: true,
    // The longest screen tests type and click a lot: on a loaded runner they outlast the default 5 s.
    testTimeout: 20_000,
    // The fixtures' times read as in Paris, whatever the machine running the tests.
    env: { TZ: 'Europe/Paris' },
  },
});
