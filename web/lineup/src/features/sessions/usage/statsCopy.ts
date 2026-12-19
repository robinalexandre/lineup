/** The agents' stats card above the Sessions list (`sessions_stats`, docs/hub-api.md §8.27). */

import { localized } from '../../../shared/i18n';

const NNB = '\u202f';

const fr = {
  title: 'Activité des agents',
  show: 'Afficher les statistiques',
  hide: 'Masquer les statistiques',
  loading: 'Calcul en cours…',
  failed: 'Les statistiques ne se chargent pas.',
  retry: 'Réessayer',
  weeksLabel: 'Semaines affichées',
  weeks: (n: number) => `${n} semaines`,
  agentTime: 'Temps de l’agent',
  sessions: 'Sessions lancées depuis l’app',
  prs: 'PR ouvertes par des sessions',
  perWeek: 'Par semaine',
  perComputer: 'Par ordinateur',
  perRepo: 'Par dépôt',
  noRepo: 'Sans dépôt',
  confidential: 'confidentiel',
  more: (n: number) => `Et ${n} autres dépôts.`,
  empty: 'Rien à compter sur cette période.',
  weekOf: (day: string) => `Semaine du ${day}`,
  hours: (h: number, m: string) => `${h} h ${m}`,
  minutes: (m: number) => `${m} min`,
  whatIsCounted: (idle: number) =>
    `Temps de l’agent${NNB}: de chaque message de la session à la réponse ou au résultat d’outil de l’agent qui le suit. Les écarts de plus de ${idle} min (attente de ta part ou de la machine) et le temps que tu passes à écrire ne comptent pas. Sessions${NNB}: celles lancées depuis l’app. PR${NNB}: les pull requests que l’agent a liées à une session lancée cette semaine-là, comptées une fois. Semaines du lundi, en UTC. Le hub calcule tout à partir de ce qu’il garde déjà${NNB}: rien de plus n’est envoyé.`,
  scopeNote: 'Les dépôts confidentiels sont laissés de côté dans cette vue.',
};

const en: typeof fr = {
  title: 'Agent activity',
  show: 'Show the statistics',
  hide: 'Hide the statistics',
  loading: 'Counting…',
  failed: 'The statistics do not load.',
  retry: 'Try again',
  weeksLabel: 'Weeks shown',
  weeks: (n: number) => `${n} weeks`,
  agentTime: 'Agent time',
  sessions: 'Sessions started from the app',
  prs: 'PRs opened by sessions',
  perWeek: 'Per week',
  perComputer: 'Per computer',
  perRepo: 'Per repository',
  noRepo: 'No repository',
  confidential: 'confidential',
  more: (n: number) => `And ${n} more repositories.`,
  empty: 'Nothing to count over this period.',
  weekOf: (day: string) => `Week of ${day}`,
  hours: (h: number, m: string) => `${h} h ${m}`,
  minutes: (m: number) => `${m} min`,
  whatIsCounted: (idle: number) =>
    `Agent time: from each message of the session to the agent’s reply or tool result that follows it. Gaps longer than ${idle} min (waiting for you or the machine) and the time you spend typing are not counted. Sessions: those started from the app. PRs: the pull requests the agent tied to a session started that week, counted once. Weeks start on Monday, in UTC. The hub counts everything from what it already holds: nothing more is sent.`,
  scopeNote: 'Confidential repositories are left out of this view.',
};

const es: typeof fr = {
  title: 'Actividad de los agentes',
  show: 'Mostrar las estadísticas',
  hide: 'Ocultar las estadísticas',
  loading: 'Contando…',
  failed: 'Las estadísticas no se cargan.',
  retry: 'Reintentar',
  weeksLabel: 'Semanas mostradas',
  weeks: (n: number) => `${n} semanas`,
  agentTime: 'Tiempo del agente',
  sessions: 'Sesiones iniciadas desde la app',
  prs: 'PR abiertas por sesiones',
  perWeek: 'Por semana',
  perComputer: 'Por ordenador',
  perRepo: 'Por repositorio',
  noRepo: 'Sin repositorio',
  confidential: 'confidencial',
  more: (n: number) => `Y ${n} repositorios más.`,
  empty: 'Nada que contar en este periodo.',
  weekOf: (day: string) => `Semana del ${day}`,
  hours: (h: number, m: string) => `${h} h ${m}`,
  minutes: (m: number) => `${m} min`,
  whatIsCounted: (idle: number) =>
    `Tiempo del agente: de cada mensaje de la sesión a la respuesta o al resultado de herramienta del agente que lo sigue. Los huecos de más de ${idle} min (esperando a ti o a la máquina) y el tiempo que pasas escribiendo no cuentan. Sesiones: las iniciadas desde la app. PR: las pull requests que el agente vinculó a una sesión iniciada esa semana, contadas una vez. Las semanas empiezan el lunes, en UTC. El hub lo calcula todo con lo que ya guarda: no se envía nada más.`,
  scopeNote: 'Los repositorios confidenciales quedan fuera de esta vista.',
};

const zh: typeof fr = {
  title: '智能体活动',
  show: '显示统计',
  hide: '隐藏统计',
  loading: '统计中…',
  failed: '统计无法加载。',
  retry: '重试',
  weeksLabel: '显示的周数',
  weeks: (n: number) => `${n} 周`,
  agentTime: '智能体时间',
  sessions: '从应用发起的会话',
  prs: '会话开启的 PR',
  perWeek: '按周',
  perComputer: '按电脑',
  perRepo: '按仓库',
  noRepo: '无仓库',
  confidential: '机密',
  more: (n: number) => `另有 ${n} 个仓库。`,
  empty: '这段时间没有可统计的内容。',
  weekOf: (day: string) => `${day} 起的一周`,
  hours: (h: number, m: string) => `${h} 小时 ${m}`,
  minutes: (m: number) => `${m} 分钟`,
  whatIsCounted: (idle: number) =>
    `智能体时间：从会话的每条消息到其后智能体的回复或工具结果。超过 ${idle} 分钟的间隔（在等你或等机器）以及你输入的时间不计入。会话：从应用发起的会话。PR：智能体关联到当周发起的会话的拉取请求，只计一次。每周从周一开始，按 UTC 计算。中心服务器完全根据已保存的内容统计：不会多发送任何数据。`,
  scopeNote: '此视图不包含机密仓库。',
};

export const statsCopy = localized({ fr, en, es, zh });
