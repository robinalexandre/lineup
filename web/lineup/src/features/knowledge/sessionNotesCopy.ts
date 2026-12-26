/** The words of « Notes de tes sessions » (docs/hub-api.md §14.8). */

import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const fr = {
  title: 'Notes de tes sessions de code',
  on: (at: string) => `Chaque matin après ${at}, ce que tes sessions ont appris devient des fiches, quel que soit l’agent.`,
  off: 'Éteint : tes sessions de code ne deviennent pas des fiches.',
  turnOn: 'Voir les fonctionnalités',
  notReady: 'L’assistant ne peut pas écrire dans tes fiches ici. Écris-les sur l’ordinateur : elles suivent tes autres fiches.',
  noSessions:
    'Aucune session de code n’arrive sur ce serveur. Envoie-les depuis tes ordinateurs, ou écris les fiches sur l’ordinateur avec le kit : elles rejoignent Lineup par Syncthing ou par ton dépôt de notes.',
  howLocal: 'Écrire les fiches sur l’ordinateur',
  howReach: 'Comment elles rejoignent Lineup',
  lastDay: (day: string) => `Dernier jour lu : ${day}`,
  notYet: 'Aucun jour lu pour l’instant.',
  written: (created: number, completed: number) =>
    `${created} ${pluralFr(created, 'fiche créée', 'fiches créées')}, ${completed} ${pluralFr(completed, 'complétée', 'complétées')} ces derniers jours`,
  failed: (text: string) => `Le dernier passage n’a pas abouti : ${text}`,
  computers: 'Qui écrit les fiches',
  writer: { server: 'le serveur', computer: 'l’ordinateur' },
  auto: (writer: string) => `Automatique (${writer})`,
  server: 'Le serveur',
  computer: 'L’ordinateur',
  professional: 'Lire aussi les sessions Pro',
  professionalHint: (n: number) =>
    `${n > 0 ? `${n} ${pluralFr(n, 'session Pro laissée', 'sessions Pro laissées')} de côté. ` : ''}Leur contenu irait à ton modèle et dans tes fiches, marquées Pro.`,
  saveFailed: 'Le choix n’a pas été enregistré.',
};

const en: typeof fr = {
  title: 'Notes from your coding sessions',
  on: (at) => `Each morning after ${at}, what your sessions taught becomes notes, whatever the agent.`,
  off: 'Off: your coding sessions do not become notes.',
  turnOn: 'See the features',
  notReady: 'The assistant cannot write to your notes here. Write them on the computer: they go where your other notes go.',
  noSessions:
    'No coding session reaches this server. Send them from your computers, or write the notes on the computer with the kit: they reach Lineup through Syncthing or your notes repository.',
  howLocal: 'Write the notes on the computer',
  howReach: 'How they reach Lineup',
  lastDay: (day) => `Last day read: ${day}`,
  notYet: 'No day read yet.',
  written: (created, completed) => `${created} ${pluralEn(created, 'note', 'notes')} created, ${completed} completed these last days`,
  failed: (text) => `The last run did not finish: ${text}`,
  computers: 'Who writes the notes',
  writer: { server: 'the server', computer: 'the computer' },
  auto: (writer) => `Automatic (${writer})`,
  server: 'The server',
  computer: 'The computer',
  professional: 'Read Pro sessions too',
  professionalHint: (n) =>
    `${n > 0 ? `${n} Pro ${pluralEn(n, 'session', 'sessions')} left out. ` : ''}Their content would go to your model and to your notes, marked Pro.`,
  saveFailed: 'The choice was not saved.',
};

const es: typeof fr = {
  title: 'Notas de tus sesiones de código',
  on: (at) => `Cada mañana, después de las ${at}, lo aprendido en tus sesiones se convierte en notas, sea cual sea el agente.`,
  off: 'Desactivado: tus sesiones de código no se convierten en notas.',
  turnOn: 'Ver las funciones',
  notReady: 'El asistente no puede escribir en tus notas aquí. Escríbelas en el ordenador: van adonde están tus otras notas.',
  noSessions:
    'Ninguna sesión de código llega a este servidor. Envíalas desde tus ordenadores, o escribe las notas en el ordenador con el kit: llegan a Lineup por Syncthing o por tu repositorio de notas.',
  howLocal: 'Escribir las notas en el ordenador',
  howReach: 'Cómo llegan a Lineup',
  lastDay: (day) => `Último día leído: ${day}`,
  notYet: 'Todavía no se ha leído ningún día.',
  written: (created, completed) =>
    `${created} ${pluralEs(created, 'nota creada', 'notas creadas')}, ${completed} ${pluralEs(completed, 'completada', 'completadas')} estos últimos días`,
  failed: (text) => `La última pasada no terminó: ${text}`,
  computers: 'Quién escribe las notas',
  writer: { server: 'el servidor', computer: 'el ordenador' },
  auto: (writer) => `Automático (${writer})`,
  server: 'El servidor',
  computer: 'El ordenador',
  professional: 'Leer también las sesiones Pro',
  professionalHint: (n) =>
    `${n > 0 ? `${n} ${pluralEs(n, 'sesión Pro apartada', 'sesiones Pro apartadas')}. ` : ''}Su contenido iría a tu modelo y a tus notas, marcadas como Pro.`,
  saveFailed: 'No se ha guardado la elección.',
};

const zh: typeof fr = {
  title: '编程会话的笔记',
  on: (at) => `每天早上 ${at} 之后，会话中值得记住的内容会写成笔记，不限编程助手。`,
  off: '已关闭：编程会话不会写成笔记。',
  turnOn: '查看功能列表',
  notReady: '助手无法在这里写入你的笔记。请在电脑上编写：它们会与你的其他笔记放在一起。',
  noSessions: '没有编程会话传到这台服务器。请从电脑上传会话，或用工具包在电脑上编写笔记：它们通过 Syncthing 或你的笔记仓库到达 Lineup。',
  howLocal: '在电脑上编写笔记',
  howReach: '它们如何到达 Lineup',
  lastDay: (day) => `最近读到：${day}`,
  notYet: '还没有读过任何一天。',
  written: (created, completed) => `最近几天新建 ${created} 篇，补充 ${completed} 篇`,
  failed: (text) => `上次运行未完成：${text}`,
  computers: '由谁编写笔记',
  writer: { server: '服务器', computer: '电脑' },
  auto: (writer) => `自动（${writer}）`,
  server: '服务器',
  computer: '电脑',
  professional: '也读取工作会话',
  professionalHint: (n) => `${n > 0 ? `已跳过 ${n} 个工作会话。` : ''}其内容会发送给你的模型，并写入标为工作的笔记。`,
  saveFailed: '选择未能保存。',
};

export const sessionNotesCopy = localized({ fr, en, es, zh });
