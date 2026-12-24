/** The words of Aujourd'hui (the native `Today` and `TodayCore` tables). */

import type { AttentionReason } from '../../api/overview';
import { assistantName } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

export type TodaySectionId = 'running' | 'attention' | 'news' | 'sinceYesterday' | 'today' | 'resume' | 'ready';

const fr = {
  title: 'Aujourd’hui',

  sentence: {
    none: 'Rien ne t’attend.',
    count: (n: number) => (n === 1 ? 'Une chose t’attend.' : `${n} choses t’attendent.`),
    checked: (time: string) => `Dernière vérification à ${time}.`,
    nextReminder: (when: string) => `Prochain rappel ${when}.`,
    whenDay: (day: string, time: string) => `${day} à ${time}`,
    whenDate: (date: string, time: string) => `le ${date} à ${time}`,
  },

  section: {
    running: 'En cours',
    attention: 'À toi',
    news: 'Nouveautés',
    sinceYesterday: 'Depuis hier',
    today: 'Aujourd’hui',
    resume: 'Reprendre',
    ready: 'Prêt',
  } satisfies Record<TodaySectionId, string>,

  /** What an item waits for (DESIGN §5, §6.2). An unknown reason shows no phrase. */
  reason: {
    conflict_fix: 'Conflit à résoudre',
    ci_requeue: 'CI à relancer',
    ci_fix: 'CI à réparer',
    changes_from_us: 'Modifications demandées',
    unread_comment: 'Nouveau commentaire',
    run_failed: 'Échec',
    review_requested: 'Revue demandée',
    due: 'À faire',
    needs_you: 'Attend ta réponse',
    failed: 'En échec',
    open_elsewhere: 'Ouvert sur un autre ordinateur',
    running: 'En cours',
    voted: 'Nouveau vote',
    ci_green: 'CI au vert',
    commented: 'Nouveau commentaire',
    run_done: 'Terminé',
    merged: 'Fusionnée',
    closed: 'Fermée',
    updated: 'Mise à jour',
    get estimated() {
      return `${assistantName()} a estimé tes repas`;
    },
    merge: 'Prête à fusionner',
    prompt: 'Demande ton accord',
    question: 'Te pose une question',
    plan: 'Plan à valider',
    deploy_waiting: 'Déploiement à revoir',
    channel_stuck: 'Toujours coupé après plusieurs redémarrages',
    channel_relink: 'Relie le téléphone à nouveau',
    channel_failed: 'Session en échec : relie le téléphone',
    tool_request: 'Un outil demande à envoyer un message',
  } satisfies Partial<Record<AttentionReason, string>>,

  /** À traiter as the "Needs you" inbox (DESIGN §5). */
  needsYou: {
    muted: 'Notifications coupées',
  },

  /** A terminal session waiting there (`live=1`): read here, answered in the terminal. */
  rowKind: {
    channel: 'Discussion',
    deployment: 'Déploiement',
    handoff: 'Handoff',
    reminder: 'Rappel',
    task: 'Tâche',
    tool: 'Outil connecté',
    prompt: 'Session',
    terminal: 'Session',
  } as Record<string, string>,
  terminal: {
    reason: {
      permission: 'Attend ton accord',
      question: 'Te pose une question',
      plan: 'Plan à valider',
      auth: 'Connexion requise',
      input: 'Attend ta réponse',
    } as Record<string, string>,
    fallback: 'Attend ta réponse',
    answerThere: 'Réponds dans le terminal',
    answerOn: (machine: string) => `Réponds sur ${machine}`,
  },

  failure: {
    github: 'Pull requests indisponibles',
    ado: 'PR Azure DevOps indisponibles',
    notes: 'Rappels et handoffs indisponibles',
  },

  meals: {
    none: 'Rien de noté aujourd’hui',
    summary: (meals: number, protein: number) => `${meals} repas · ${protein} g prot`,
    protein: 'Protéines',
    energy: 'Énergie',
    photo: 'Photo du repas',
    gauge: (label: string, value: string, unit: string, low: string, high: string, band: string) =>
      `${label}, ${value} ${unit}, ${band} de ${low} à ${high}.`,
    under: 'sous la cible',
    within: 'dans la cible',
    over: 'au-dessus de la cible',
  },

  workout: {
    last: (day: string, session: string) => `Dernière séance : ${day} · ${session}`,
    lastUndated: (session: string) => `Dernière séance : ${session}`,
  },

  ready: {
    prs: (n: number) => `${n} ${pluralFr(n, 'PR prête à fusionner', 'PR prêtes à fusionner')}`,
    issues: (n: number) => `${n} ${pluralFr(n, 'issue mise à jour', 'issues mises à jour')}`,
    other: (n: number) => `${n} ${pluralFr(n, 'autre élément prêt', 'autres éléments prêts')}`,
    show: 'Afficher',
    hide: 'Masquer',
  },

  task: {
    by: (agent: string) => `Par ${agent}`,
    now: 'maintenant',
  },

  session: {
    when: (age: string, machine: string) => `${age} · ${machine}`,
  },

  running: {
    since: (elapsed: string) => `depuis ${elapsed}`,
  },

  empty: 'Rien ici pour l’instant.',

  /** « Nouveautés »: a row read, or the whole section (DESIGN §5). */
  read: {
    action: 'Marquer comme lu',
    all: 'Tout marquer lu',
    toast: 'Marqué comme lu',
    allToast: 'Nouveautés marquées comme lues',
  },

  /** À traiter: a row marked handled leaves until something new happens on it (§5.1). */
  handled: {
    action: 'Marquer comme traité',
    toast: 'Marqué comme traité',
  },

  /** The Perso hero card (DESIGN §7.1). */
  hero: {
    label: 'À la une en Perso',
    resume: 'Reprendre',
    start: 'Commencer',
    step: (step: number, steps: number) => `étape ${step} sur ${steps}`,
    run: {
      kicker: 'Séance en cours',
      title: (session: string) => `Reprendre · ${session}`,
    },
    timer: {
      kicker: 'Minuteur',
      ringing: 'Minuteur terminé',
      done: 'C’est prêt.',
      stop: 'Arrêter',
      all: 'Voir les minuteurs',
      others: (n: number) => `et ${n} ${pluralFr(n, 'autre', 'autres')}`,
    },
    cooking: {
      kicker: 'Reprendre pas à pas',
    },
    meal: {
      kicker: 'Journal alimentaire',
      title: (moment: string) => `${moment} ?`,
      subtitle: 'Rien de noté pour ce repas.',
      text: 'Noter un repas',
    },
    next: {
      kicker: 'Prochaine séance',
      title: (session: string, estimate: string) => `${session} · ${estimate}`,
    },
    moment: {
      breakfast: 'Petit-déjeuner',
      lunch: 'Déjeuner',
      dinner: 'Dîner',
    },
  },
};

const en: typeof fr = {
  title: 'Today',

  sentence: {
    none: 'Nothing is waiting for you.',
    count: (n: number) => (n === 1 ? 'One thing is waiting for you.' : `${n} things are waiting for you.`),
    checked: (time: string) => `Last checked at ${time}.`,
    nextReminder: (when: string) => `Next reminder ${when}.`,
    whenDay: (day: string, time: string) => `${day} at ${time}`,
    whenDate: (date: string, time: string) => `on ${date} at ${time}`,
  },

  section: {
    running: 'Running',
    attention: 'Needs you',
    news: 'New',
    sinceYesterday: 'Since yesterday',
    today: 'Today',
    resume: 'Resume',
    ready: 'Ready',
  },

  reason: {
    conflict_fix: 'Conflict to resolve',
    ci_requeue: 'CI to rerun',
    ci_fix: 'CI to fix',
    changes_from_us: 'Changes requested',
    unread_comment: 'New comment',
    run_failed: 'Failed',
    review_requested: 'Review requested',
    due: 'To do',
    needs_you: 'Waiting for your answer',
    failed: 'Failed',
    open_elsewhere: 'Open on another computer',
    running: 'Running',
    voted: 'New vote',
    ci_green: 'CI green',
    commented: 'New comment',
    run_done: 'Done',
    merged: 'Merged',
    closed: 'Closed',
    updated: 'Updated',
    get estimated() {
      return `${assistantName()} estimated your meals`;
    },
    merge: 'Ready to merge',
    prompt: 'Needs your approval',
    question: 'Asks you a question',
    plan: 'Plan to approve',
    deploy_waiting: 'Deployment to review',
    channel_stuck: 'Still down after several restarts',
    channel_relink: 'Link the phone again',
    channel_failed: 'Session failed: link the phone again',
    tool_request: 'A tool asks to send a message',
  },

  needsYou: {
    muted: 'Notifications muted',
  },

  rowKind: {
    channel: 'Chat',
    deployment: 'Deployment',
    handoff: 'Handoff',
    reminder: 'Reminder',
    task: 'Task',
    tool: 'Connected tool',
    prompt: 'Session',
    terminal: 'Session',
  },
  terminal: {
    reason: {
      permission: 'Needs your approval',
      question: 'Asks you a question',
      plan: 'Plan to approve',
      auth: 'Sign-in needed',
      input: 'Waiting for your answer',
    },
    fallback: 'Waiting for your answer',
    answerThere: 'Answer in the terminal',
    answerOn: (machine: string) => `Answer on ${machine}`,
  },

  failure: {
    github: 'Pull requests unavailable',
    ado: 'Azure DevOps PRs unavailable',
    notes: 'Reminders and handoffs unavailable',
  },

  meals: {
    none: 'Nothing logged today',
    summary: (meals: number, protein: number) =>
      `${meals} ${pluralEn(meals, 'meal', 'meals')} · ${protein} g protein`,
    protein: 'Protein',
    energy: 'Energy',
    photo: 'Meal photo',
    gauge: (label: string, value: string, unit: string, low: string, high: string, band: string) =>
      `${label}, ${value} ${unit}, ${band} of ${low} to ${high}.`,
    under: 'under the target',
    within: 'within the target',
    over: 'over the target',
  },

  workout: {
    last: (day: string, session: string) => `Last session: ${day} · ${session}`,
    lastUndated: (session: string) => `Last session: ${session}`,
  },

  ready: {
    prs: (n: number) => `${n} ${pluralEn(n, 'PR ready to merge', 'PRs ready to merge')}`,
    issues: (n: number) => `${n} ${pluralEn(n, 'issue updated', 'issues updated')}`,
    other: (n: number) => `${n} ${pluralEn(n, 'other item ready', 'other items ready')}`,
    show: 'Show',
    hide: 'Hide',
  },

  task: {
    by: (agent: string) => `By ${agent}`,
    now: 'now',
  },

  session: {
    when: (age: string, machine: string) => `${age} · ${machine}`,
  },

  running: {
    since: (elapsed: string) => `for ${elapsed}`,
  },

  read: {
    action: 'Mark as read',
    all: 'Mark all as read',
    toast: 'Marked as read',
    allToast: 'News marked as read',
  },

  handled: {
    action: 'Mark as handled',
    toast: 'Marked as handled',
  },

  empty: 'Nothing here yet.',

  hero: {
    label: 'Featured in Personal',
    resume: 'Resume',
    start: 'Start',
    step: (step: number, steps: number) => `step ${step} of ${steps}`,
    run: {
      kicker: 'Session in progress',
      title: (session: string) => `Resume · ${session}`,
    },
    timer: {
      kicker: 'Timer',
      ringing: 'Timer done',
      done: 'It’s ready.',
      stop: 'Stop',
      all: 'See timers',
      others: (n: number) => `and ${n} ${pluralEn(n, 'other', 'others')}`,
    },
    cooking: {
      kicker: 'Resume step by step',
    },
    meal: {
      kicker: 'Food journal',
      title: (moment: string) => `${moment}?`,
      subtitle: 'Nothing logged for this meal.',
      text: 'Log a meal',
    },
    next: {
      kicker: 'Next session',
      title: (session: string, estimate: string) => `${session} · ${estimate}`,
    },
    moment: {
      breakfast: 'Breakfast',
      lunch: 'Lunch',
      dinner: 'Dinner',
    },
  },
};

const es: typeof fr = {
  title: 'Hoy',

  sentence: {
    none: 'Nada te espera.',
    count: (n: number) => (n === 1 ? 'Una cosa te espera.' : `${n} cosas te esperan.`),
    checked: (time: string) => `Última comprobación a las ${time}.`,
    nextReminder: (when: string) => `Próximo recordatorio: ${when}.`,
    whenDay: (day: string, time: string) => `${day} a las ${time}`,
    whenDate: (date: string, time: string) => `el ${date} a las ${time}`,
  },

  section: {
    running: 'En curso',
    attention: 'Te necesitan',
    news: 'Novedades',
    sinceYesterday: 'Desde ayer',
    today: 'Hoy',
    resume: 'Retomar',
    ready: 'Listo',
  },

  reason: {
    conflict_fix: 'Conflicto por resolver',
    ci_requeue: 'CI por relanzar',
    ci_fix: 'CI por arreglar',
    changes_from_us: 'Cambios solicitados',
    unread_comment: 'Nuevo comentario',
    run_failed: 'Fallido',
    review_requested: 'Revisión solicitada',
    due: 'Pendiente',
    needs_you: 'Espera tu respuesta',
    failed: 'Con errores',
    open_elsewhere: 'Abierto en otro ordenador',
    running: 'En curso',
    voted: 'Nuevo voto',
    ci_green: 'CI en verde',
    commented: 'Nuevo comentario',
    run_done: 'Terminado',
    merged: 'Fusionada',
    closed: 'Cerrada',
    updated: 'Actualizada',
    get estimated() {
      return `${assistantName()} estimó tus comidas`;
    },
    merge: 'Lista para fusionar',
    prompt: 'Pide tu aprobación',
    question: 'Te hace una pregunta',
    plan: 'Plan por aprobar',
    deploy_waiting: 'Despliegue por revisar',
    channel_stuck: 'Sigue caído tras varios reinicios',
    channel_relink: 'Vuelve a vincular el teléfono',
    channel_failed: 'Sesión fallida: vuelve a vincular el teléfono',
    tool_request: 'Una herramienta pide enviar un mensaje',
  },

  needsYou: {
    muted: 'Notificaciones silenciadas',
  },

  rowKind: {
    channel: 'Chat',
    deployment: 'Despliegue',
    handoff: 'Handoff',
    reminder: 'Recordatorio',
    task: 'Tarea',
    tool: 'Herramienta conectada',
    prompt: 'Sesión',
    terminal: 'Sesión',
  },
  terminal: {
    reason: {
      permission: 'Espera tu aprobación',
      question: 'Te hace una pregunta',
      plan: 'Plan por aprobar',
      auth: 'Hay que iniciar sesión',
      input: 'Espera tu respuesta',
    },
    fallback: 'Espera tu respuesta',
    answerThere: 'Responde en el terminal',
    answerOn: (machine: string) => `Responde en ${machine}`,
  },

  failure: {
    github: 'Pull requests no disponibles',
    ado: 'PR de Azure DevOps no disponibles',
    notes: 'Recordatorios y handoffs no disponibles',
  },

  meals: {
    none: 'Nada anotado hoy',
    summary: (meals: number, protein: number) => `Comidas: ${meals} · ${protein} g prot.`,
    protein: 'Proteínas',
    energy: 'Energía',
    photo: 'Foto de la comida',
    gauge: (label: string, value: string, unit: string, low: string, high: string, band: string) =>
      `${label}, ${value} ${unit}, ${band} de ${low} a ${high}.`,
    under: 'por debajo del objetivo',
    within: 'dentro del objetivo',
    over: 'por encima del objetivo',
  },

  workout: {
    last: (day: string, session: string) => `Última sesión: ${day} · ${session}`,
    lastUndated: (session: string) => `Última sesión: ${session}`,
  },

  ready: {
    prs: (n: number) => `${n} ${pluralEs(n, 'PR lista para fusionar', 'PR listas para fusionar')}`,
    issues: (n: number) => `${n} ${pluralEs(n, 'issue actualizada', 'issues actualizadas')}`,
    other: (n: number) => `${n} ${pluralEs(n, 'elemento más listo', 'elementos más listos')}`,
    show: 'Mostrar',
    hide: 'Ocultar',
  },

  task: {
    by: (agent: string) => `Por ${agent}`,
    now: 'ahora',
  },

  session: {
    when: (age: string, machine: string) => `${age} · ${machine}`,
  },

  running: {
    since: (elapsed: string) => `desde hace ${elapsed}`,
  },

  read: {
    action: 'Marcar como leído',
    all: 'Marcar todo como leído',
    toast: 'Marcado como leído',
    allToast: 'Novedades marcadas como leídas',
  },

  handled: {
    action: 'Marcar como gestionado',
    toast: 'Marcado como gestionado',
  },

  empty: 'Aquí no hay nada por ahora.',

  hero: {
    label: 'Destacado en Personal',
    resume: 'Retomar',
    start: 'Empezar',
    step: (step: number, steps: number) => `paso ${step} de ${steps}`,
    run: {
      kicker: 'Sesión en curso',
      title: (session: string) => `Retomar · ${session}`,
    },
    timer: {
      kicker: 'Temporizador',
      ringing: 'Temporizador terminado',
      done: 'Ya está listo.',
      stop: 'Detener',
      all: 'Ver temporizadores',
      others: (n: number) => `y ${n} más`,
    },
    cooking: {
      kicker: 'Retomar paso a paso',
    },
    meal: {
      kicker: 'Diario de comidas',
      title: (moment: string) => `¿${moment}?`,
      subtitle: 'Nada anotado para esta comida.',
      text: 'Anotar una comida',
    },
    next: {
      kicker: 'Próxima sesión',
      title: (session: string, estimate: string) => `${session} · ${estimate}`,
    },
    moment: {
      breakfast: 'Desayuno',
      lunch: 'Almuerzo',
      dinner: 'Cena',
    },
  },
};

const zh: typeof fr = {
  title: '今天',

  sentence: {
    none: '没有等你处理的事。',
    count: (n: number) => (n === 1 ? '有一件事在等你。' : `有 ${n} 件事在等你。`),
    checked: (time: string) => `上次检查：${time}。`,
    nextReminder: (when: string) => `下一个提醒：${when}。`,
    whenDay: (day: string, time: string) => `${day} ${time}`,
    whenDate: (date: string, time: string) => `${date} ${time}`,
  },

  section: {
    running: '进行中',
    attention: '需要你处理',
    news: '新动态',
    sinceYesterday: '昨天以来',
    today: '今天',
    resume: '继续',
    ready: '就绪',
  },

  reason: {
    conflict_fix: '冲突待解决',
    ci_requeue: 'CI 待重跑',
    ci_fix: 'CI 待修复',
    changes_from_us: '已请求修改',
    unread_comment: '新评论',
    run_failed: '失败',
    review_requested: '请求审查',
    due: '待办',
    needs_you: '等你回复',
    failed: '出错',
    open_elsewhere: '在另一台电脑上打开',
    running: '进行中',
    voted: '新投票',
    ci_green: 'CI 通过',
    commented: '新评论',
    run_done: '已完成',
    merged: '已合并',
    closed: '已关闭',
    updated: '已更新',
    get estimated() {
      return `${assistantName()}估算了你的餐食`;
    },
    merge: '可以合并',
    prompt: '等你同意',
    question: '向你提问',
    plan: '待批准的计划',
    deploy_waiting: '待审查的部署',
    channel_stuck: '多次重启后仍未恢复',
    channel_relink: '请重新关联手机',
    channel_failed: '会话失败：请重新关联手机',
    tool_request: '有工具请求发送消息',
  },

  needsYou: {
    muted: '通知已静音',
  },

  rowKind: {
    channel: '聊天',
    deployment: '部署',
    handoff: '交接',
    reminder: '提醒',
    task: '任务',
    tool: '已连接的工具',
    prompt: '会话',
    terminal: '会话',
  },
  terminal: {
    reason: {
      permission: '等你批准',
      question: '向你提问',
      plan: '计划待确认',
      auth: '需要登录',
      input: '等你回复',
    },
    fallback: '等你回复',
    answerThere: '请在终端中回答',
    answerOn: (machine: string) => `请在 ${machine} 上回答`,
  },

  failure: {
    github: '拉取请求不可用',
    ado: 'Azure DevOps PR 不可用',
    notes: '提醒和交接不可用',
  },

  meals: {
    none: '今天还没有记录',
    summary: (meals: number, protein: number) => `${meals} 餐 · 蛋白质 ${protein} 克`,
    protein: '蛋白质',
    energy: '能量',
    photo: '餐食照片',
    gauge: (label: string, value: string, unit: string, low: string, high: string, band: string) =>
      `${label} ${value} ${unit}，${band}（${low} 至 ${high}）。`,
    under: '低于目标',
    within: '在目标范围内',
    over: '高于目标',
  },

  workout: {
    last: (day: string, session: string) => `上次训练：${day} · ${session}`,
    lastUndated: (session: string) => `上次训练：${session}`,
  },

  ready: {
    prs: (n: number) => `${n} 个 PR 可以合并`,
    issues: (n: number) => `${n} 个议题已更新`,
    other: (n: number) => `另有 ${n} 项已就绪`,
    show: '显示',
    hide: '隐藏',
  },

  task: {
    by: (agent: string) => `由 ${agent} 执行`,
    now: '现在',
  },

  session: {
    when: (age: string, machine: string) => `${age} · ${machine}`,
  },

  running: {
    since: (elapsed: string) => `已进行 ${elapsed}`,
  },

  read: {
    action: '标为已读',
    all: '全部标为已读',
    toast: '已标为已读',
    allToast: '新动态已标为已读',
  },

  handled: {
    action: '标为已处理',
    toast: '已标为已处理',
  },

  empty: '这里暂时没有内容。',

  hero: {
    label: '个人精选',
    resume: '继续',
    start: '开始',
    step: (step: number, steps: number) => `第 ${step} 步，共 ${steps} 步`,
    run: {
      kicker: '训练进行中',
      title: (session: string) => `继续 · ${session}`,
    },
    timer: {
      kicker: '计时器',
      ringing: '计时结束',
      done: '好了。',
      stop: '停止',
      all: '查看计时器',
      others: (n: number) => `及另外 ${n} 个`,
    },
    cooking: {
      kicker: '继续分步烹饪',
    },
    meal: {
      kicker: '饮食日志',
      title: (moment: string) => `${moment}？`,
      subtitle: '这一餐还没有记录。',
      text: '记录一餐',
    },
    next: {
      kicker: '下次训练',
      title: (session: string, estimate: string) => `${session} · ${estimate}`,
    },
    moment: {
      breakfast: '早餐',
      lunch: '午餐',
      dinner: '晚餐',
    },
  },
};

export const todayCopy = localized({ fr, en, es, zh });
