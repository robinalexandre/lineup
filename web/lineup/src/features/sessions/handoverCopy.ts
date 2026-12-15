/**
 * The words of handing a session over and of continuing it after a usage limit resets
 * (docs/hub-api.md §8.16, the native `Sessions.xcstrings`), one table per language.
 */

import { localized } from '../../shared/i18n';

const fr = {
  label: 'Reprise de la session',
  continuedFrom: 'Reprise de',
  continuedIn: 'Reprise dans',
  untitled: 'Session sans titre',
  handOff: 'Passer à…',
  handOffTo: (agent: string) => `Passer à ${agent}`,
  handOffHint: 'Une nouvelle session démarre dans le même dossier, avec une consigne qui renvoie vers la transcription de celle-ci.',
  handedOff: 'Nouvelle session lancée',
  queued: (at: string) => `Reprise automatique après la réinitialisation, vers ${at}`,
  offered: (at: string) => `La limite d’usage se réinitialise vers ${at}. Choisis « Continuer après la réinitialisation » depuis l’app Apple.`,
  sent: 'La session a repris après la réinitialisation.',
  skipped: 'Reprise abandonnée : tu as écrit à la session entre-temps.',
  failed: 'La reprise automatique n’a pas pu partir.',
  cancel: 'Annuler la reprise',
  cancelled: 'Reprise annulée',
};

const en: typeof fr = {
  label: 'Session continuation',
  continuedFrom: 'Continued from',
  continuedIn: 'Continued in',
  untitled: 'Untitled session',
  handOff: 'Hand off to…',
  handOffTo: (agent: string) => `Hand off to ${agent}`,
  handOffHint: 'A new session starts in the same folder, with a prompt that points at this one’s transcript.',
  handedOff: 'New session started',
  queued: (at: string) => `Continues by itself after the reset, around ${at}`,
  offered: (at: string) => `The usage limit resets around ${at}. Choose “Continue after the reset” from the Apple app.`,
  sent: 'The session continued after the reset.',
  skipped: 'Continuation dropped: you wrote to the session meanwhile.',
  failed: 'The automatic continuation could not go.',
  cancel: 'Cancel the continuation',
  cancelled: 'Continuation cancelled',
};

const es: typeof fr = {
  label: 'Continuación de la sesión',
  continuedFrom: 'Continuación de',
  continuedIn: 'Continuada en',
  untitled: 'Sesión sin título',
  handOff: 'Pasar a…',
  handOffTo: (agent: string) => `Pasar a ${agent}`,
  handOffHint: 'Una sesión nueva empieza en la misma carpeta, con una indicación que apunta a la transcripción de esta.',
  handedOff: 'Sesión nueva iniciada',
  queued: (at: string) => `Continúa sola tras el reinicio, hacia las ${at}`,
  offered: (at: string) => `El límite de uso se reinicia hacia las ${at}. Elige «Continuar tras el reinicio» desde la app de Apple.`,
  sent: 'La sesión continuó tras el reinicio.',
  skipped: 'Continuación descartada: escribiste en la sesión mientras tanto.',
  failed: 'La continuación automática no pudo salir.',
  cancel: 'Cancelar la continuación',
  cancelled: 'Continuación cancelada',
};

const zh: typeof fr = {
  label: '会话续接',
  continuedFrom: '续自',
  continuedIn: '续于',
  untitled: '未命名会话',
  handOff: '交给…',
  handOffTo: (agent: string) => `交给 ${agent}`,
  handOffHint: '会在同一文件夹中开启一个新会话，其提示指向本会话的记录。',
  handedOff: '已开启新会话',
  queued: (at: string) => `重置后会自动继续，约 ${at}`,
  offered: (at: string) => `使用限额约在 ${at} 重置。请在 Apple 应用中选择“重置后继续”。`,
  sent: '会话已在重置后继续。',
  skipped: '已放弃续接：你在此期间给会话写了消息。',
  failed: '自动续接未能发出。',
  cancel: '取消续接',
  cancelled: '已取消续接',
};

export const handoverCopy = localized({ fr, en, es, zh });
