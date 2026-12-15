/**
 * The words of the shortcuts help sheet and the palette's new entries (`Search.xcstrings` on the
 * native apps), one table per language.
 */

import { localized } from '../shared/i18n';

const fr = {
  title: 'Raccourcis clavier',
  close: 'Fermer',
  newSession: 'Nouvelle session',
  computers: 'Ouvrir les ordinateurs',
  help: 'Afficher les raccourcis clavier',
  groups: { general: 'Général', sessions: 'Sessions', prompt: 'Question en attente' },
  keys: {
    palette: 'Ouvrir la palette',
    help: 'Afficher cette aide',
    next: 'Session suivante',
    previous: 'Session précédente',
    composer: 'Aller au champ de message',
    sendNow: 'Envoyer maintenant',
    changes: 'Ouvrir les modifications',
    approve: 'Ouvrir la confirmation pour autoriser la demande',
    deny: 'Refuser la demande affichée',
  },
};

const en: typeof fr = {
  title: 'Keyboard shortcuts',
  close: 'Close',
  newSession: 'New session',
  computers: 'Open computers',
  help: 'Show keyboard shortcuts',
  groups: { general: 'General', sessions: 'Sessions', prompt: 'Pending question' },
  keys: {
    palette: 'Open the palette',
    help: 'Show this help',
    next: 'Next session',
    previous: 'Previous session',
    composer: 'Focus the message field',
    sendNow: 'Send now',
    changes: 'Open the changes',
    approve: 'Open the confirmation to allow the prompt',
    deny: 'Deny the prompt in view',
  },
};

const es: typeof fr = {
  title: 'Atajos de teclado',
  close: 'Cerrar',
  newSession: 'Nueva sesión',
  computers: 'Abrir los ordenadores',
  help: 'Mostrar los atajos de teclado',
  groups: { general: 'General', sessions: 'Sesiones', prompt: 'Pregunta pendiente' },
  keys: {
    palette: 'Abrir la paleta',
    help: 'Mostrar esta ayuda',
    next: 'Sesión siguiente',
    previous: 'Sesión anterior',
    composer: 'Ir al campo de mensaje',
    sendNow: 'Enviar ahora',
    changes: 'Abrir los cambios',
    approve: 'Abrir la confirmación para permitir la solicitud',
    deny: 'Denegar la solicitud visible',
  },
};

const zh: typeof fr = {
  title: '键盘快捷键',
  close: '关闭',
  newSession: '新建会话',
  computers: '打开电脑列表',
  help: '显示键盘快捷键',
  groups: { general: '通用', sessions: '会话', prompt: '待处理的提问' },
  keys: {
    palette: '打开命令面板',
    help: '显示此帮助',
    next: '下一个会话',
    previous: '上一个会话',
    composer: '聚焦消息输入框',
    sendNow: '立即发送',
    changes: '打开更改',
    approve: '打开确认框以允许当前请求',
    deny: '拒绝当前请求',
  },
};

export const shortcutsCopy = localized({ fr, en, es, zh });
