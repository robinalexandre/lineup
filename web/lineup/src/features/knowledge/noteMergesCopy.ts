/** The words of « Fiches regroupées » (docs/hub-api.md §14.9). */

import { localized } from '../../shared/i18n';

const fr = {
  title: 'Fiches regroupées',
  help: 'La nuit, les fiches de tes assistants sur un même sujet n’en font plus qu’une. Les tiennes ne changent jamais.',
  from: (titles: string[]) => `À partir de\u202f: ${titles.join('\u202f; ')}`,
  undo: 'Séparer',
  undoNamed: (title: string) => `Séparer\u202f: ${title}`,
  undone: 'Les fiches sont séparées, comme avant. Elles reviennent dans la carte sous quelques minutes.',
  changed: 'Cette fiche a changé depuis\u202f: elle ne peut plus être séparée.',
  failed: 'Les fiches n’ont pas été séparées. Réessaie.',
};

const en: typeof fr = {
  title: 'Notes brought together',
  help: 'At night, your assistants’ notes on one subject become a single one. Yours never change.',
  from: (titles) => `Made from: ${titles.join('; ')}`,
  undo: 'Put apart',
  undoNamed: (title) => `Put apart: ${title}`,
  undone: 'The notes are apart again, as before. They come back on the map within a few minutes.',
  changed: 'This note was changed since: it can’t be put apart any more.',
  failed: 'The notes were not put apart. Try again.',
};

const es: typeof fr = {
  title: 'Notas reunidas',
  help: 'Por la noche, las notas de tus asistentes sobre un mismo tema pasan a ser una sola. Las tuyas nunca cambian.',
  from: (titles) => `A partir de: ${titles.join('; ')}`,
  undo: 'Separar',
  undoNamed: (title) => `Separar: ${title}`,
  undone: 'Las notas están separadas, como antes. Vuelven al mapa en unos minutos.',
  changed: 'Esta nota ha cambiado desde entonces: ya no se puede separar.',
  failed: 'Las notas no se han separado. Inténtalo de nuevo.',
};

const zh: typeof fr = {
  title: '已合并的笔记',
  help: '夜间，助手们就同一主题写的笔记会合并成一条。你自己的笔记绝不会改动。',
  from: (titles) => `来自：${titles.join('；')}`,
  undo: '拆开',
  undoNamed: (title) => `拆开：${title}`,
  undone: '笔记已恢复成原来的样子，几分钟内会重新出现在图谱中。',
  changed: '这条笔记后来有改动，无法再拆开。',
  failed: '笔记未能拆开，请重试。',
};

export const noteMergesCopy = localized({ fr, en, es, zh });
