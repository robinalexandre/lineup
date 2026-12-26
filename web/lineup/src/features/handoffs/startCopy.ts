/** The words of starting a handoff as a coding session (docs/hub-api.md §6.2). */

import { localized } from '../../shared/i18n';

const NNBSP = '\u202F';

const fr = {
  action: 'Démarrer une session',
  title: 'Démarrer ce handoff',
  computer: 'Ordinateur',
  agent: 'Agent',
  folder: 'Dossier',
  scope: 'Ce qu’il peut faire',
  footnote: 'La session tourne sur cet ordinateur avec l’agent choisi. Ce qui demande ton accord t’attend dans Lineup.',
  start: 'Démarrer',
  started: (machine: string) => `Session démarrée sur ${machine}`,
  already: 'Ce handoff avait déjà sa session.',
  open: 'Ouvrir la session',
  none: 'Aucun ordinateur n’est prêt à recevoir une session depuis Lineup.',
  settings: 'Réglages › Sessions',
  runsAlone: 'Ce handoff s’exécute déjà seul, ou un job l’a pris.',
  changed: `Ce handoff a changé entre-temps${NNBSP}: relis-le avant de le démarrer.`,
  folderNeeded: 'Choisis le dossier où travailler.',
  actsUnasked: (agent: string) =>
    `${agent} peut modifier des fichiers et lancer des commandes sans te demander, sauf si ses propres réglages disent le contraire.`,
  notReadOnly: 'Lineup ne peut pas limiter cet agent à la lecture. Choisis un autre agent, ou laisse-le modifier.',
  acceptUnasked: 'J’accepte qu’il agisse sans me demander',
  copyPrompt: 'Copier la note en prompt',
  promptDetail: 'À coller dans ton agent de code, dans le dossier du projet.',
};

const en: typeof fr = {
  action: 'Start a session',
  title: 'Start this handoff',
  computer: 'Computer',
  agent: 'Agent',
  folder: 'Folder',
  scope: 'What it may do',
  footnote: 'The session runs on that computer with the agent you pick. Whatever needs your approval waits for you in Lineup.',
  start: 'Start',
  started: (machine) => `Session started on ${machine}`,
  already: 'This handoff already had its session.',
  open: 'Open the session',
  none: 'No computer is ready to take a session from Lineup.',
  settings: 'Settings › Sessions',
  runsAlone: 'This handoff already runs by itself, or a job took it.',
  changed: 'This handoff changed in the meantime: read it again before starting it.',
  folderNeeded: 'Pick the folder to work in.',
  actsUnasked: (agent) => `${agent} may edit files and run commands without asking you, unless its own settings say otherwise.`,
  notReadOnly: 'Lineup cannot hold this agent to reading only. Pick another agent, or let it edit.',
  acceptUnasked: 'I accept that it acts without asking me',
  copyPrompt: 'Copy the note as a prompt',
  promptDetail: 'Paste it in your coding agent, in the project’s folder.',
};

const es: typeof fr = {
  action: 'Iniciar una sesión',
  title: 'Iniciar este handoff',
  computer: 'Ordenador',
  agent: 'Agente',
  folder: 'Carpeta',
  scope: 'Lo que puede hacer',
  footnote: 'La sesión se ejecuta en ese ordenador con el agente que elijas. Lo que necesite tu permiso te espera en Lineup.',
  start: 'Iniciar',
  started: (machine) => `Sesión iniciada en ${machine}`,
  already: 'Este handoff ya tenía su sesión.',
  open: 'Abrir la sesión',
  none: 'Ningún ordenador está listo para recibir una sesión desde Lineup.',
  settings: 'Ajustes › Sesiones',
  runsAlone: 'Este handoff ya se ejecuta solo, o un job lo ha tomado.',
  changed: 'Este handoff ha cambiado entretanto: vuelve a leerlo antes de iniciarlo.',
  folderNeeded: 'Elige la carpeta en la que trabajar.',
  actsUnasked: (agent) =>
    `${agent} puede modificar archivos y ejecutar comandos sin preguntarte, salvo que sus propios ajustes digan lo contrario.`,
  notReadOnly: 'Lineup no puede limitar este agente a la lectura. Elige otro agente o deja que modifique.',
  acceptUnasked: 'Acepto que actúe sin preguntarme',
  copyPrompt: 'Copiar la nota como prompt',
  promptDetail: 'Pégala en tu agente de código, en la carpeta del proyecto.',
};

const zh: typeof fr = {
  action: '启动会话',
  title: '启动这个交接',
  computer: '电脑',
  agent: '智能体',
  folder: '文件夹',
  scope: '它可以做什么',
  footnote: '会话会在那台电脑上用你选择的智能体运行。需要你批准的操作会在 Lineup 中等你。',
  start: '启动',
  started: (machine) => `已在 ${machine} 上启动会话`,
  already: '这个交接已经有会话了。',
  open: '打开会话',
  none: '没有电脑可以接收来自 Lineup 的会话。',
  settings: '设置 › 会话',
  runsAlone: '这个交接已经会自动运行，或已被某个任务接手。',
  changed: '这个交接在此期间有改动：请先重新阅读再启动。',
  folderNeeded: '选择要工作的文件夹。',
  actsUnasked: (agent) => `${agent} 可能会不经询问就修改文件和运行命令，除非它自己的设置另有规定。`,
  notReadOnly: 'Lineup 无法将这个智能体限制为只读。请选择其他智能体，或允许它修改。',
  acceptUnasked: '我同意它不经询问就行动',
  copyPrompt: '将交接复制为提示词',
  promptDetail: '在项目文件夹中，把它粘贴到你的编程智能体里。',
};

export const startCopy = localized({ fr, en, es, zh });
