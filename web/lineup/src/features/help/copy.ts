/** The words of the Help page. */

import { assistantName } from '../../shared/assistant';
import { localized } from '../../shared/i18n';

const fr = {
  intro: 'Lineup réunit au même endroit ce qui t’attend sur tes ordinateurs, dans ton code et dans ta journée.',
  words: 'Les mots de Lineup',
  today: { term: 'Aujourd’hui', text: 'Tout ce qui t’attend, puis ta journée.' },
  handoff: { term: 'Handoff', text: 'Une note qui passe un travail d’un ordinateur ou d’une session à l’autre.' },
  session: { term: 'Session', text: 'La conversation d’un agent de code sur l’un de tes ordinateurs.' },
  pullRequests: { term: 'Pull requests', text: 'Tes changements de code en relecture, et ce que chacun attend.' },
  assistant: {
    term: 'Assistant',
    get text() {
      return `${assistantName()} te répond et fait des tâches pour toi. Il te demande avant toute action sensible.`;
    },
  },
  start: 'Aller plus loin',
  connect: 'Connecter un ordinateur',
  shortcuts: 'Raccourcis clavier',
  docs: 'Documentation complète',
  pipelines: 'Les exécutions des pipelines de tes dépôts, et celles qui ont échoué.',
  watches: 'Ce que l’assistant surveille pour toi, comme un prix.',
  knowledge: 'Les notes que toi et tes agents gardez pour plus tard.',
  portrait: 'Ce que l’assistant a compris de toi, et que tu peux corriger.',
};

const en: typeof fr = {
  intro: 'Lineup puts what is waiting for you on your computers, in your code and in your day in one place.',
  words: 'Lineup’s words',
  today: { term: 'Today', text: 'Everything waiting for you, then your day.' },
  handoff: { term: 'Handoff', text: 'A note that passes work from one computer or session to another.' },
  session: { term: 'Session', text: 'A coding agent’s conversation on one of your computers.' },
  pullRequests: { term: 'Pull requests', text: 'Your code changes under review, and what each one waits for.' },
  assistant: {
    term: 'Assistant',
    get text() {
      return `${assistantName()} answers you and does tasks for you. It asks you before anything sensitive.`;
    },
  },
  start: 'Going further',
  connect: 'Connect a computer',
  shortcuts: 'Keyboard shortcuts',
  docs: 'Full documentation',
  pipelines: 'The runs of your repositories’ pipelines, and the ones that failed.',
  watches: 'What the assistant keeps checking for you, such as a price.',
  knowledge: 'The notes you and your agents keep for later.',
  portrait: 'What the assistant has understood about you, which you can correct.',
};

const es: typeof fr = {
  intro: 'Lineup reúne en un solo sitio lo que te espera en tus ordenadores, en tu código y en tu día.',
  words: 'Las palabras de Lineup',
  today: { term: 'Hoy', text: 'Todo lo que te espera y después tu día.' },
  handoff: { term: 'Handoff', text: 'Una nota que pasa un trabajo de un ordenador o una sesión a otro.' },
  session: { term: 'Sesión', text: 'La conversación de un agente de código en uno de tus ordenadores.' },
  pullRequests: { term: 'Pull requests', text: 'Tus cambios de código en revisión y lo que espera cada uno.' },
  assistant: {
    term: 'Asistente',
    get text() {
      return `${assistantName()} te responde y hace tareas por ti. Te pregunta antes de cualquier acción delicada.`;
    },
  },
  start: 'Para seguir',
  connect: 'Conectar un ordenador',
  shortcuts: 'Atajos de teclado',
  docs: 'Documentación completa',
  pipelines: 'Las ejecuciones de los pipelines de tus repositorios y las que han fallado.',
  watches: 'Lo que el asistente vigila por ti, como un precio.',
  knowledge: 'Las notas que tú y tus agentes guardáis para más tarde.',
  portrait: 'Lo que el asistente ha entendido de ti y que puedes corregir.',
};

const zh: typeof fr = {
  intro: 'Lineup 把你的电脑、代码和日程里等着你的事汇总到一处。',
  words: 'Lineup 的用语',
  today: { term: '今天', text: '所有等着你的事，然后是你的一天。' },
  handoff: { term: '交接', text: '把工作从一台电脑或一个会话交给另一个的笔记。' },
  session: { term: '会话', text: '你某台电脑上与编程代理的一段对话。' },
  pullRequests: { term: 'Pull requests', text: '正在评审的代码改动，以及每个改动在等什么。' },
  assistant: {
    term: '助手',
    get text() {
      return `${assistantName()} 会回答你，并替你完成任务。敏感操作之前会先问你。`;
    },
  },
  start: '继续了解',
  connect: '连接电脑',
  shortcuts: '键盘快捷键',
  docs: '完整文档',
  pipelines: '你仓库中流水线的运行记录，以及失败的运行。',
  watches: '助手持续为你留意的事项，例如价格。',
  knowledge: '你和你的智能体留存备用的笔记。',
  portrait: '助手对你的了解，你可以更正。',
};

export const helpCopy = localized({ fr, en, es, zh });
