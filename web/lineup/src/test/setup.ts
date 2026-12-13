import '@testing-library/jest-dom/vitest';
import { cleanup, configure } from '@testing-library/react';
import { afterEach, beforeEach } from 'vitest';
import { tokenStore } from '../auth/tokenStore';
import { aboutStore } from '../shared/assistant';
import { resetUsage } from '../shared/usage';

// A loaded runner can take more than the default second to render a screen from its mocked
// answers: findBy and waitFor wait for the state they check, not for the machine's speed.
configure({ asyncUtilTimeout: 5000 });

// Tests name the assistant as a server would, so the copy that names it is checked too.
beforeEach(() => {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
  // The usage tracker sends nothing in a test unless that test asks for it.
  resetUsage();
});

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  tokenStore.reset();
});

// jsdom has no matchMedia.
if (!window.matchMedia) {
  window.matchMedia = (query: string) =>
    ({
      matches: false,
      media: query,
      onchange: null,
      addEventListener: () => undefined,
      removeEventListener: () => undefined,
      addListener: () => undefined,
      removeListener: () => undefined,
      dispatchEvent: () => false,
    }) as MediaQueryList;
}
