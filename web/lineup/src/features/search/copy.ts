/**
 * The words of Recherche and the palette (the native `Search.xcstrings`, DESIGN §3.5, §8), one
 * table per language.
 */

import { assistantName, assistantPossessive, ofAssistant } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const NB = ' ';
const NNB = ' ';
const fr = {
  title: 'Recherche',
  field: 'PR, rappels, recettes, sessions…',
  paletteField: 'Chercher ou lancer une action',
  paletteHint: 'Tape > pour les actions, #412 pour une PR, @repo pour un dépôt.',
  paletteTitle: 'Palette de commandes',
  results: 'Résultats',

  group: {
    actions: 'Actions',
    reminders: 'Rappels',
    handoffs: 'Handoffs',
    get tasks() {
      return `Tâches ${ofAssistant()}`;
    },
    pullRequests: 'Pull requests',
    pipelines: 'Pipelines',
    issues: 'Issues',
    programmes: 'Programmes',
    recipes: 'Recettes',
    guides: 'Pas à pas',
    notes: 'Fiches',
    meals: 'Repas',
    sessions: 'Sessions',
  },

  filter: {
    label: 'Filtrer par type',
    pullRequests: 'PR',
    sessions: 'Sessions',
    reminders: 'Rappels',
    recipes: 'Recettes',
    empty: (name: string) => `Aucun élément dans «${NB}${name}${NB}» pour l’instant.`,
  },

  section: {
    inbox: 'À toi',
    suggestions: 'Suggestions',
    recents: 'Récents',
    recentQueries: 'Recherches récentes',
    itemActions: 'Actions',
  },

  recent: {
    clear: 'Effacer',
    hint: 'Relance cette recherche',
  },

  seeAll: (n: number) => (n < 2 ? 'Voir le résultat' : `Voir les ${n} résultats`),
  empty: (q: string) => `Rien pour «${NB}${q}${NB}».`,
  emptyFiltered: (q: string, filter: string) => `Rien pour «${NB}${q}${NB}» dans ${filter}.`,
  emptyEverywhere: 'Chercher partout',
  emptyAutomations: 'Chercher aussi dans les automatisations',
  sessionsOffline: 'Recherche dans les sessions indisponible hors ligne.',
  hits: (n: number) => `${n} ${pluralFr(n,'passage', 'passages')}`,
  untitled: 'Session sans titre',

  action: {
    open: 'Ouvrir',
    browser: 'Ouvrir dans le navigateur',
    copyLink: 'Copier le lien',
    copyResume: 'Copier la commande de reprise',
    delegate: 'Confier à un agent…',
    linkCopied: 'Lien copié',
    resumeCopied: 'Commande de reprise copiée',
    copyFailed: 'Le presse-papiers n’est pas accessible.',
  },

  verb: {
    go: (place: string) => `Aller à ${place}`,
    sessionsSearch: 'Chercher dans les sessions…',
    sessionsQuery: (q: string) => `Chercher «${NB}${q}${NB}» dans les sessions`,
    refresh: 'Actualiser',
    scopeAll: 'Tout afficher',
    scopePro: 'Passer en Pro',
    scopePerso: 'Passer en Perso',
  },

  hint: {
    move: 'Choisir',
    open: 'Ouvrir',
    actions: 'Actions',
    back: 'Retour',
  },

  context: {
    review: (author: string) => `Revue demandée par ${author}`,
    for: (target: string) => `pour ${target}`,
    repeats: 'se répète',
    sessions: (n: number) => `${n} ${pluralFr(n,'séance', 'séances')}`,
    steps: (n: number) => `${n} ${pluralFr(n,'étape', 'étapes')}`,
    meal: (time: string) => `Repas de ${time}`,
  },

  day: {
    today: 'aujourd’hui',
    tomorrow: 'demain',
    yesterday: 'hier',
  },

  issue: {
    open: 'Ouverte',
    closed: 'Fermée',
  },

  build: {
    canceled: 'Annulé',
    failed: 'Échoué',
    partially_succeeded: 'Réussi en partie',
    queued: 'En file d’attente',
    running: 'En cours',
    succeeded: 'Réussi',
    unknown: 'État inconnu',
  } as Record<string, string>,

  waiting: {
    abandoned: 'Abandonnée',
    changes_from_us: 'Changements demandés',
    ci: 'CI en cours',
    ci_fix: 'CI à réparer',
    ci_requeue: 'CI à relancer',
    closed: 'Fermée',
    conflict_fix: 'Conflit',
    merge: 'Prête à fusionner',
    merged: 'Fusionnée',
    review: 'En attente de revue',
    review_then_ci_requeue: 'Revue, puis CI à relancer',
  } as Record<string, string>,
  mergeFirst: (n: number) => `Après #${n}`,

  scopeLabel: (name: string) => `Espace affiché${NNB}: ${name}`,
};

const en: typeof fr = {
  title: 'Search',
  field: 'PRs, reminders, recipes, sessions…',
  paletteField: 'Search or run an action',
  paletteHint: 'Type > for actions, #412 for a PR, @repo for a repo.',
  paletteTitle: 'Command palette',
  results: 'Results',

  group: {
    actions: 'Actions',
    reminders: 'Reminders',
    handoffs: 'Handoffs',
    get tasks() {
      return `${assistantPossessive()} tasks`;
    },
    pullRequests: 'Pull requests',
    pipelines: 'Pipelines',
    issues: 'Issues',
    programmes: 'Programmes',
    recipes: 'Recipes',
    guides: 'Guides',
    notes: 'Notes',
    meals: 'Meals',
    sessions: 'Sessions',
  },

  filter: {
    label: 'Filter by type',
    pullRequests: 'PR',
    sessions: 'Sessions',
    reminders: 'Reminders',
    recipes: 'Recipes',
    empty: (name: string) => `Nothing in “${name}” yet.`,
  },

  section: {
    inbox: 'Needs you',
    suggestions: 'Suggestions',
    recents: 'Recent',
    recentQueries: 'Recent searches',
    itemActions: 'Actions',
  },

  recent: {
    clear: 'Clear',
    hint: 'Runs this search again',
  },

  seeAll: (n: number) => (n < 2 ? 'See the result' : `See the ${n} results`),
  empty: (q: string) => `Nothing for “${q}”.`,
  emptyFiltered: (q: string, filter: string) => `Nothing for “${q}” in ${filter}.`,
  emptyEverywhere: 'Search everywhere',
  emptyAutomations: 'Search the automations too',
  sessionsOffline: 'Search in sessions is unavailable offline.',
  hits: (n: number) => `${n} ${pluralEn(n, 'match', 'matches')}`,
  untitled: 'Untitled session',

  action: {
    open: 'Open',
    browser: 'Open in the browser',
    copyLink: 'Copy the link',
    copyResume: 'Copy the resume command',
    delegate: 'Hand off to an agent…',
    linkCopied: 'Link copied',
    resumeCopied: 'Resume command copied',
    copyFailed: 'The clipboard isn’t available.',
  },

  verb: {
    go: (place: string) => `Go to ${place}`,
    sessionsSearch: 'Search the sessions…',
    sessionsQuery: (q: string) => `Search “${q}” in the sessions`,
    refresh: 'Refresh',
    scopeAll: 'Show all',
    scopePro: 'Switch to Work',
    scopePerso: 'Switch to Personal',
  },

  hint: {
    move: 'Choose',
    open: 'Open',
    actions: 'Actions',
    back: 'Back',
  },

  context: {
    review: (author: string) => `Review requested by ${author}`,
    for: (target: string) => `for ${target}`,
    repeats: 'repeats',
    sessions: (n: number) => `${n} ${pluralEn(n, 'session', 'sessions')}`,
    steps: (n: number) => `${n} ${pluralEn(n, 'step', 'steps')}`,
    meal: (time: string) => `Meal at ${time}`,
  },

  day: {
    today: 'today',
    tomorrow: 'tomorrow',
    yesterday: 'yesterday',
  },

  issue: {
    open: 'Open',
    closed: 'Closed',
  },

  build: {
    canceled: 'Cancelled',
    failed: 'Failed',
    partially_succeeded: 'Partly succeeded',
    queued: 'Queued',
    running: 'Running',
    succeeded: 'Succeeded',
    unknown: 'Unknown state',
  },

  waiting: {
    abandoned: 'Abandoned',
    changes_from_us: 'Changes requested',
    ci: 'CI running',
    ci_fix: 'CI to fix',
    ci_requeue: 'CI to rerun',
    closed: 'Closed',
    conflict_fix: 'Conflict',
    merge: 'Ready to merge',
    merged: 'Merged',
    review: 'Waiting for review',
    review_then_ci_requeue: 'Review, then CI to rerun',
  },
  mergeFirst: (n: number) => `After #${n}`,

  scopeLabel: (name: string) => `Space shown: ${name}`,
};

const es: typeof fr = {
  title: 'Buscar',
  field: 'PR, recordatorios, recetas, sesiones…',
  paletteField: 'Buscar o ejecutar una acción',
  paletteHint: 'Escribe > para las acciones, #412 para una PR, @repo para un repositorio.',
  paletteTitle: 'Paleta de comandos',
  results: 'Resultados',

  group: {
    actions: 'Acciones',
    reminders: 'Recordatorios',
    handoffs: 'Handoffs',
    get tasks() {
      return `Tareas de ${assistantName()}`;
    },
    pullRequests: 'Pull requests',
    pipelines: 'Pipelines',
    issues: 'Issues',
    programmes: 'Programas',
    recipes: 'Recetas',
    guides: 'Guías',
    notes: 'Notas',
    meals: 'Comidas',
    sessions: 'Sesiones',
  },

  filter: {
    label: 'Filtrar por tipo',
    pullRequests: 'PR',
    sessions: 'Sesiones',
    reminders: 'Recordatorios',
    recipes: 'Recetas',
    empty: (name: string) => `Todavía no hay nada en «${name}».`,
  },

  section: {
    inbox: 'Te necesitan',
    suggestions: 'Sugerencias',
    recents: 'Recientes',
    recentQueries: 'Búsquedas recientes',
    itemActions: 'Acciones',
  },

  recent: {
    clear: 'Borrar',
    hint: 'Repite esta búsqueda',
  },

  seeAll: (n: number) => (n < 2 ? 'Ver el resultado' : `Ver los ${n} resultados`),
  empty: (q: string) => `Nada para «${q}».`,
  emptyFiltered: (q: string, filter: string) => `Nada para «${q}» en ${filter}.`,
  emptyEverywhere: 'Buscar en todas partes',
  emptyAutomations: 'Buscar también en las automatizaciones',
  sessionsOffline: 'La búsqueda en las sesiones no está disponible sin conexión.',
  hits: (n: number) => `${n} ${pluralEs(n, 'coincidencia', 'coincidencias')}`,
  untitled: 'Sesión sin título',

  action: {
    open: 'Abrir',
    browser: 'Abrir en el navegador',
    copyLink: 'Copiar el enlace',
    copyResume: 'Copiar el comando para retomar',
    delegate: 'Encargárselo a un agente…',
    linkCopied: 'Enlace copiado',
    resumeCopied: 'Comando para retomar copiado',
    copyFailed: 'No se puede acceder al portapapeles.',
  },

  verb: {
    go: (place: string) => `Ir a ${place}`,
    sessionsSearch: 'Buscar en las sesiones…',
    sessionsQuery: (q: string) => `Buscar «${q}» en las sesiones`,
    refresh: 'Actualizar',
    scopeAll: 'Mostrar todo',
    scopePro: 'Cambiar a Trabajo',
    scopePerso: 'Cambiar a Personal',
  },

  hint: {
    move: 'Elegir',
    open: 'Abrir',
    actions: 'Acciones',
    back: 'Atrás',
  },

  context: {
    review: (author: string) => `Revisión pedida por ${author}`,
    for: (target: string) => `para ${target}`,
    repeats: 'se repite',
    sessions: (n: number) => `${n} ${pluralEs(n, 'sesión', 'sesiones')}`,
    steps: (n: number) => `${n} ${pluralEs(n, 'paso', 'pasos')}`,
    meal: (time: string) => `Comida de las ${time}`,
  },

  day: {
    today: 'hoy',
    tomorrow: 'mañana',
    yesterday: 'ayer',
  },

  issue: {
    open: 'Abierta',
    closed: 'Cerrada',
  },

  build: {
    canceled: 'Cancelado',
    failed: 'Fallido',
    partially_succeeded: 'Éxito parcial',
    queued: 'En cola',
    running: 'En curso',
    succeeded: 'Correcto',
    unknown: 'Estado desconocido',
  },

  waiting: {
    abandoned: 'Abandonada',
    changes_from_us: 'Cambios solicitados',
    ci: 'CI en curso',
    ci_fix: 'CI por arreglar',
    ci_requeue: 'CI por relanzar',
    closed: 'Cerrada',
    conflict_fix: 'Conflicto',
    merge: 'Lista para fusionar',
    merged: 'Fusionada',
    review: 'Esperando revisión',
    review_then_ci_requeue: 'Revisión y luego CI por relanzar',
  },
  mergeFirst: (n: number) => `Después de #${n}`,

  scopeLabel: (name: string) => `Espacio mostrado: ${name}`,
};

const zh: typeof fr = {
  title: '搜索',
  field: 'PR、提醒、食谱、会话…',
  paletteField: '搜索或执行操作',
  paletteHint: '输入 > 查看操作，#412 查找 PR，@repo 查找仓库。',
  paletteTitle: '命令面板',
  results: '结果',

  group: {
    actions: '操作',
    reminders: '提醒',
    handoffs: '交接',
    get tasks() {
      return `${assistantName()}的任务`;
    },
    pullRequests: '拉取请求',
    pipelines: '流水线',
    issues: '议题',
    programmes: '训练计划',
    recipes: '食谱',
    guides: '指南',
    notes: '笔记',
    meals: '餐',
    sessions: '会话',
  },

  filter: {
    label: '按类型筛选',
    pullRequests: 'PR',
    sessions: '会话',
    reminders: '提醒',
    recipes: '食谱',
    empty: (name: string) => `“${name}”中还没有内容。`,
  },

  section: {
    inbox: '需要你处理',
    suggestions: '建议',
    recents: '最近',
    recentQueries: '最近搜索',
    itemActions: '操作',
  },

  recent: {
    clear: '清除',
    hint: '重新运行这次搜索',
  },

  seeAll: (n: number) => (n < 2 ? '查看结果' : `查看全部 ${n} 个结果`),
  empty: (q: string) => `没有与“${q}”相关的结果。`,
  emptyFiltered: (q: string, filter: string) => `在${filter}中没有与“${q}”相关的结果。`,
  emptyEverywhere: '全局搜索',
  emptyAutomations: '也在自动化中搜索',
  sessionsOffline: '离线时无法搜索会话。',
  hits: (n: number) => `${n} 处匹配`,
  untitled: '无标题会话',

  action: {
    open: '打开',
    browser: '在浏览器中打开',
    copyLink: '复制链接',
    copyResume: '复制恢复命令',
    delegate: '交给智能体…',
    linkCopied: '链接已复制',
    resumeCopied: '恢复命令已复制',
    copyFailed: '无法访问剪贴板。',
  },

  verb: {
    go: (place: string) => `前往${place}`,
    sessionsSearch: '搜索会话…',
    sessionsQuery: (q: string) => `在会话中搜索“${q}”`,
    refresh: '刷新',
    scopeAll: '显示全部',
    scopePro: '切换到“工作”',
    scopePerso: '切换到“个人”',
  },

  hint: {
    move: '选择',
    open: '打开',
    actions: '操作',
    back: '返回',
  },

  context: {
    review: (author: string) => `${author} 请求审查`,
    for: (target: string) => `给 ${target}`,
    repeats: '重复',
    sessions: (n: number) => `${n} 次训练`,
    steps: (n: number) => `${n} 个步骤`,
    meal: (time: string) => `${time} 的餐`,
  },

  day: {
    today: '今天',
    tomorrow: '明天',
    yesterday: '昨天',
  },

  issue: {
    open: '开放',
    closed: '已关闭',
  },

  build: {
    canceled: '已取消',
    failed: '失败',
    partially_succeeded: '部分成功',
    queued: '排队中',
    running: '运行中',
    succeeded: '成功',
    unknown: '状态未知',
  },

  waiting: {
    abandoned: '已放弃',
    changes_from_us: '已请求修改',
    ci: 'CI 运行中',
    ci_fix: 'CI 待修复',
    ci_requeue: 'CI 待重跑',
    closed: '已关闭',
    conflict_fix: '冲突',
    merge: '可合并',
    merged: '已合并',
    review: '等待审查',
    review_then_ci_requeue: '先审查，再重跑 CI',
  },
  mergeFirst: (n: number) => `在 #${n} 之后`,

  scopeLabel: (name: string) => `显示的空间：${name}`,
};

export const searchCopy = localized({ fr, en, es, zh });
