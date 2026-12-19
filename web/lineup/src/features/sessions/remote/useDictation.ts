/** Dictation into the composer through the browser's speech recognition; only final phrases are added. */

import { useCallback, useEffect, useRef, useState } from 'react';
import { language } from '../../../shared/i18n';
import { recognizerClass, speechLanguage, type Recognizer } from './composerAids';

export type DictationProblem = 'denied' | 'failed';

export function useDictation(onSpoken: (spoken: string) => void, onProblem: (problem: DictationProblem) => void) {
  const supported = recognizerClass() !== null;
  const [listening, setListening] = useState(false);
  const active = useRef<Recognizer | null>(null);
  const spoken = useRef(onSpoken);
  const problem = useRef(onProblem);
  spoken.current = onSpoken;
  problem.current = onProblem;

  const stop = useCallback(() => {
    active.current?.stop();
  }, []);

  const start = useCallback(() => {
    const Recognition = recognizerClass();
    if (!Recognition || active.current) return;
    const recognizer = new Recognition();
    recognizer.lang = speechLanguage(language());
    recognizer.continuous = true;
    recognizer.interimResults = false;
    recognizer.onresult = (event) => {
      for (let i = event.resultIndex; i < event.results.length; i += 1) {
        const result = event.results[i]!;
        if (result.isFinal) spoken.current(result[0].transcript);
      }
    };
    recognizer.onerror = (event) => {
      if (event.error === 'no-speech' || event.error === 'aborted') return;
      problem.current(event.error === 'not-allowed' || event.error === 'service-not-allowed' ? 'denied' : 'failed');
    };
    recognizer.onend = () => {
      active.current = null;
      setListening(false);
    };
    active.current = recognizer;
    setListening(true);
    try {
      recognizer.start();
    } catch {
      active.current = null;
      setListening(false);
      problem.current('failed');
    }
  }, []);

  useEffect(
    () => () => {
      active.current?.abort();
      active.current = null;
    },
    [],
  );

  return { supported, listening, start, stop };
}
