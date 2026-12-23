/** The words of the window around the screens (the native app's `Shell` table). */

import { assistantName, assistantPossessive, ofAssistant } from '../shared/assistant';
import { localized } from '../shared/i18n';

/** The narrow no-break space before a French colon. */
const NNBSP = ' ';

const fr = {
  appName: 'Lineup',
  groups: {
    pro: 'Pro',
    perso: 'Perso',
    health: 'Santé',
  },
  place: {
    activity: 'Activité et objectifs',
    healthProfile: 'Mon profil',
    today: 'Aujourd’hui',
    chat: 'Discussion',
    knowledge: 'Savoir',
    portrait: 'Portrait',
    dreams: 'Rêves',
    places: 'Lieux',
    pullRequests: 'Pull requests',
    reviews: 'Revues demandées',
    pipelines: 'Pipelines',
    issues: 'Issues',
    proReminders: 'Rappels',
    handoffs: 'Handoffs',
    sessions: 'Sessions',
    sport: 'Sport',
    animalTranslation: 'Traduction animale',
    meals: 'Journal alimentaire',
    persoProjects: 'Projets',
    proProjects: 'Projets',
    persoBanking: 'Comptes bancaires',
    proBanking: 'Comptes bancaires',
    recipes: 'Recettes',
    guides: 'Pas à pas',
    persoReminders: 'Rappels',
    get tasks() {
      return `Tâches ${ofAssistant()}`;
    },
    mails: 'Mails',
    watches: 'Veilles',
    timers: 'Minuteurs',
    search: 'Recherche',
    settings: 'Réglages',
  },
  /** What each place is for, in one line: its toolbar, its row in a hub, its empty pane. */
  about: {
    activity: 'Tes objectifs et ta semaine en un coup d’œil',
    healthProfile: 'Poids, but et objectifs du jour',
    today: 'Ce qui t’attend, puis ta journée',
    get chat() {
      return `Écrire ou parler à ${assistantName()}`;
    },
    knowledge: 'Tes notes et leurs liens',
    get portrait() {
      return `Ce que ${assistantName()} a retenu de toi, à corriger ou effacer`;
    },
    get dreams() {
      return `Les idées que ${assistantName()} a eues pendant la nuit`;
    },
    places: 'Les lieux surveillés, et ce qui se passe quand tu y arrives',
    pullRequests: 'Tes PR, et ce que chacune attend',
    reviews: 'Les PR qui attendent ta revue',
    pipelines: 'Les builds et déploiements que tu suis',
    issues: 'Les issues que tu suis',
    proReminders: 'Ce que tu dois te rappeler au travail',
    handoffs: 'Le travail passé d’un ordinateur à l’autre',
    sessions: 'Tes sessions de code, sur tous tes ordinateurs',
    sport: 'Tes programmes et tes séances',
    animalTranslation: 'Ce que veulent peut-être dire ses sons',
    meals: 'Tes repas, avec calories et protéines estimées',
    persoProjects: 'Les longues tâches découpées en étapes',
    proProjects: 'Les longues tâches découpées en étapes',
    persoBanking: 'Les soldes et derniers mouvements de tes banques',
    proBanking: 'Les comptes pro et leurs derniers mouvements',
    recipes: 'Tes recettes, à suivre en cuisinant',
    guides: 'Des marches à suivre, une étape à la fois',
    persoReminders: 'Ce que tu dois te rappeler à la maison',
    get tasks() {
      return `Ce que ${assistantName()} fait pour toi, tout seul`;
    },
    get mails() {
      return `Ce que ${assistantName()} fait seul sur tes mails`;
    },
    watches: 'Les recherches et les prix que tu suis',
    timers: 'Tes minuteurs en cours',
    search: 'Tout Lineup, en une recherche',
    settings: 'Cet appareil, tes comptes et les fonctions',
  },
  compose: {
    title: 'Nouveau',
    reminder: 'Rappel',
    handoff: 'Handoff vers un ordinateur',
    mealPhoto: 'Photo d’un repas',
    mealText: 'Repas en quelques mots',
    timer: 'Minuteur',
  },
  tabs: 'Navigation',
  backTo: (place: string) => `Retour à ${place}`,
  sidebar: 'Barre latérale',
  refresh: 'Actualiser',
  search: 'Rechercher dans Lineup',
  settings: 'Réglages',
  sync: {
    fresh: (time: string) => `À jour · ${time}`,
    offline: (time: string) => `Hors ligne · données de ${time}`,
    failed: (time: string) => `Synchro en échec · ${time}`,
    unpaired: 'Non appairé',
    loading: 'Préparation…',
  },
  plainHttp: {
    badge: 'Non chiffré',
    detail: `Connexion sans HTTPS sur le réseau local${NNBSP}: quelqu’un sur le même Wi-Fi pourrait voir tes échanges. À éviter sur un Wi-Fi partagé.`,
  },
  palette: {
    title: 'Palette de commandes',
    placeholder: 'Chercher une PR, un rappel, une action…',
    soon: 'Bientôt : la recherche et les actions arrivent ici.',
    goTo: (place: string) => `Aller à ${place}`,
  },
  shortcuts: {
    hint: 'Raccourcis : Ctrl K palette, Ctrl 1 2 3 espace, Ctrl R actualiser, J K se déplacer.',
  },
  placeholder: {
    soon: 'Bientôt.',
    item: (id: string) => `Élément : ${id}`,
  },
  notFound: 'Cette page n’existe pas.',
  backToToday: 'Revenir à Aujourd’hui',
};

const en: typeof fr = {
  appName: 'Lineup',
  groups: {
    pro: 'Work',
    perso: 'Personal',
    health: 'Health',
  },
  place: {
    activity: 'Activity and goals',
    healthProfile: 'My profile',
    today: 'Today',
    chat: 'Chat',
    knowledge: 'Knowledge',
    portrait: 'Portrait',
    dreams: 'Dreams',
    places: 'Places',
    pullRequests: 'Pull requests',
    reviews: 'Review requests',
    pipelines: 'Pipelines',
    issues: 'Issues',
    proReminders: 'Reminders',
    handoffs: 'Handoffs',
    sessions: 'Sessions',
    sport: 'Sport',
    animalTranslation: 'Animal translation',
    meals: 'Food journal',
    persoProjects: 'Projects',
    proProjects: 'Projects',
    persoBanking: 'Bank accounts',
    proBanking: 'Bank accounts',
    recipes: 'Recipes',
    guides: 'Guides',
    persoReminders: 'Reminders',
    get tasks() {
      return `${assistantPossessive()} tasks`;
    },
    mails: 'Mail',
    watches: 'Watches',
    timers: 'Timers',
    search: 'Search',
    settings: 'Settings',
  },
  about: {
    activity: 'Your goals and this week at a glance',
    healthProfile: 'Weight, goal and daily targets',
    today: 'What’s waiting for you, then your day',
    get chat() {
      return `Write or talk to ${assistantName()}`;
    },
    knowledge: 'Your notes and how they connect',
    get portrait() {
      return `What ${assistantName()} remembers about you, to correct or erase`;
    },
    get dreams() {
      return `Ideas ${assistantName()} had overnight`;
    },
    places: 'Places being watched, and what happens when you arrive',
    pullRequests: 'Your PRs, and what each one is waiting for',
    reviews: 'PRs waiting for your review',
    pipelines: 'The builds and deployments you follow',
    issues: 'The issues you follow',
    proReminders: 'What you need to remember at work',
    handoffs: 'Work passed from one computer to another',
    sessions: 'Your coding sessions, on all your computers',
    sport: 'Your programmes and workouts',
    animalTranslation: 'What your animal’s sounds may mean',
    meals: 'Your meals, with estimated calories and protein',
    persoProjects: 'Long tasks broken into steps',
    proProjects: 'Long tasks broken into steps',
    persoBanking: 'Your banks’ balances and recent movements',
    proBanking: 'Business accounts and their recent movements',
    recipes: 'Your recipes, to follow while cooking',
    guides: 'How-tos, one step at a time',
    persoReminders: 'What you need to remember at home',
    get tasks() {
      return `What ${assistantName()} does for you, by itself`;
    },
    get mails() {
      return `What ${assistantName()} does by itself with your email`;
    },
    watches: 'The searches and prices you follow',
    timers: 'Your running timers',
    search: 'All of Lineup, in one search',
    settings: 'This device, your accounts and features',
  },
  compose: {
    title: 'New',
    reminder: 'Reminder',
    handoff: 'Handoff to a computer',
    mealPhoto: 'Photo of a meal',
    mealText: 'Meal in a few words',
    timer: 'Timer',
  },
  tabs: 'Navigation',
  backTo: (place: string) => `Back to ${place}`,
  sidebar: 'Sidebar',
  refresh: 'Refresh',
  search: 'Search Lineup',
  settings: 'Settings',
  sync: {
    fresh: (time: string) => `Up to date · ${time}`,
    offline: (time: string) => `Offline · data from ${time}`,
    failed: (time: string) => `Sync failed · ${time}`,
    unpaired: 'Not paired',
    loading: 'Preparing…',
  },
  plainHttp: {
    badge: 'Not encrypted',
    detail:
      'Connected without HTTPS on the home network: someone on the same Wi-Fi could see what you exchange. Avoid a shared Wi-Fi.',
  },
  palette: {
    title: 'Command palette',
    placeholder: 'Find a PR, a reminder, an action…',
    soon: 'Coming soon: search and actions will show here.',
    goTo: (place: string) => `Go to ${place}`,
  },
  shortcuts: {
    hint: 'Shortcuts: Ctrl K palette, Ctrl 1 2 3 space, Ctrl R refresh, J K move.',
  },
  placeholder: {
    soon: 'Coming soon.',
    item: (id: string) => `Item: ${id}`,
  },
  notFound: 'This page doesn’t exist.',
  backToToday: 'Back to Today',
};

const es: typeof fr = {
  appName: 'Lineup',
  groups: {
    pro: 'Trabajo',
    perso: 'Personal',
    health: 'Salud',
  },
  place: {
    activity: 'Actividad y objetivos',
    healthProfile: 'Mi perfil',
    today: 'Hoy',
    chat: 'Chat',
    knowledge: 'Conocimiento',
    portrait: 'Retrato',
    dreams: 'Sueños',
    places: 'Lugares',
    mails: 'Correo',
    watches: 'Seguimientos',
    pullRequests: 'Pull requests',
    reviews: 'Revisiones solicitadas',
    pipelines: 'Pipelines',
    issues: 'Issues',
    proReminders: 'Recordatorios',
    handoffs: 'Handoffs',
    sessions: 'Sesiones',
    sport: 'Deporte',
    animalTranslation: 'Traducción animal',
    meals: 'Diario de comidas',
    persoProjects: 'Proyectos',
    proProjects: 'Proyectos',
    persoBanking: 'Cuentas bancarias',
    proBanking: 'Cuentas bancarias',
    recipes: 'Recetas',
    guides: 'Guías',
    persoReminders: 'Recordatorios',
    get tasks() {
      return `Tareas de ${assistantName()}`;
    },
    timers: 'Temporizadores',
    search: 'Buscar',
    settings: 'Ajustes',
  },
  about: {
    activity: 'Tus objetivos y la semana de un vistazo',
    healthProfile: 'Peso, meta y objetivos del día',
    today: 'Lo que te espera y, después, tu día',
    get chat() {
      return `Escribe o habla con ${assistantName()}`;
    },
    knowledge: 'Tus notas y sus enlaces',
    get portrait() {
      return `Lo que ${assistantName()} recuerda de ti, para corregir o borrar`;
    },
    get dreams() {
      return `Las ideas que ${assistantName()} tuvo por la noche`;
    },
    places: 'Los lugares vigilados y lo que pasa cuando llegas',
    pullRequests: 'Tus PR y lo que espera cada una',
    reviews: 'Las PR que esperan tu revisión',
    pipelines: 'Los builds y despliegues que sigues',
    issues: 'Las issues que sigues',
    proReminders: 'Lo que debes recordar en el trabajo',
    handoffs: 'El trabajo que pasa de un ordenador a otro',
    sessions: 'Tus sesiones de código, en todos tus ordenadores',
    sport: 'Tus programas y entrenamientos',
    animalTranslation: 'Lo que pueden significar los sonidos de tu animal',
    meals: 'Tus comidas, con calorías y proteínas estimadas',
    persoProjects: 'Tareas largas divididas en pasos',
    proProjects: 'Tareas largas divididas en pasos',
    persoBanking: 'Los saldos y últimos movimientos de tus bancos',
    proBanking: 'Las cuentas de empresa y sus últimos movimientos',
    recipes: 'Tus recetas, para seguirlas al cocinar',
    guides: 'Instrucciones, un paso cada vez',
    persoReminders: 'Lo que debes recordar en casa',
    get tasks() {
      return `Lo que ${assistantName()} hace por ti, sin que lo pidas`;
    },
    get mails() {
      return `Lo que ${assistantName()} hace por su cuenta en tu correo`;
    },
    watches: 'Las búsquedas y los precios que sigues',
    timers: 'Tus temporizadores en marcha',
    search: 'Todo Lineup, en una búsqueda',
    settings: 'Este dispositivo, tus cuentas y las funciones',
  },
  compose: {
    title: 'Nuevo',
    reminder: 'Recordatorio',
    handoff: 'Handoff a un ordenador',
    mealPhoto: 'Foto de una comida',
    mealText: 'Comida en pocas palabras',
    timer: 'Temporizador',
  },
  tabs: 'Navegación',
  backTo: (place: string) => `Volver a ${place}`,
  sidebar: 'Barra lateral',
  refresh: 'Actualizar',
  search: 'Buscar en Lineup',
  settings: 'Ajustes',
  sync: {
    fresh: (time: string) => `Al día · ${time}`,
    offline: (time: string) => `Sin conexión · datos de ${time}`,
    failed: (time: string) => `Sincronización fallida · ${time}`,
    unpaired: 'Sin vincular',
    loading: 'Preparando…',
  },
  plainHttp: {
    badge: 'Sin cifrar',
    detail:
      'Conectado sin HTTPS en la red local: alguien en la misma Wi-Fi podría ver lo que intercambias. Evítalo en una Wi-Fi compartida.',
  },
  palette: {
    title: 'Paleta de comandos',
    placeholder: 'Busca una PR, un recordatorio, una acción…',
    soon: 'Próximamente: la búsqueda y las acciones aparecerán aquí.',
    goTo: (place: string) => `Ir a ${place}`,
  },
  shortcuts: {
    hint: 'Atajos: Ctrl K paleta, Ctrl 1 2 3 espacio, Ctrl R actualizar, J K moverse.',
  },
  placeholder: {
    soon: 'Próximamente.',
    item: (id: string) => `Elemento: ${id}`,
  },
  notFound: 'Esta página no existe.',
  backToToday: 'Volver a Hoy',
};

const zh: typeof fr = {
  appName: 'Lineup',
  groups: {
    pro: '工作',
    perso: '个人',
    health: '健康',
  },
  place: {
    activity: '活动与目标',
    healthProfile: '我的资料',
    today: '今天',
    chat: '聊天',
    knowledge: '知识库',
    portrait: '画像',
    dreams: '梦境',
    places: '地点',
    mails: '邮件',
    watches: '关注',
    pullRequests: '拉取请求',
    reviews: '审查请求',
    pipelines: '流水线',
    issues: '议题',
    proReminders: '提醒',
    handoffs: '交接',
    sessions: '会话',
    sport: '运动',
    animalTranslation: '动物翻译',
    meals: '饮食日志',
    persoProjects: '项目',
    proProjects: '项目',
    persoBanking: '银行账户',
    proBanking: '银行账户',
    recipes: '食谱',
    guides: '指南',
    persoReminders: '提醒',
    get tasks() {
      return `${assistantName()}的任务`;
    },
    timers: '计时器',
    search: '搜索',
    settings: '设置',
  },
  about: {
    activity: '你的目标与本周概览',
    healthProfile: '体重、目标和每日目标',
    today: '等你处理的事，然后是你的一天',
    get chat() {
      return `给${assistantName()}发文字或语音`;
    },
    knowledge: '你的笔记及其关联',
    get portrait() {
      return `${assistantName()}记住的关于你的事，可更正或删除`;
    },
    get dreams() {
      return `${assistantName()}夜里想到的点子`;
    },
    places: '关注的地点，以及你到达时会发生什么',
    pullRequests: '你的 PR，以及每个 PR 在等什么',
    reviews: '等你审查的 PR',
    pipelines: '你关注的构建和部署',
    issues: '你关注的议题',
    proReminders: '工作中要记得的事',
    handoffs: '在电脑之间交接的工作',
    sessions: '你所有电脑上的编程会话',
    sport: '你的训练计划和训练记录',
    animalTranslation: '你的动物的声音可能意味着什么',
    meals: '你的餐食，附估算的热量和蛋白质',
    persoProjects: '拆分成步骤的长期任务',
    proProjects: '拆分成步骤的长期任务',
    persoBanking: '你的银行余额和最近的交易',
    proBanking: '企业账户和最近的交易',
    recipes: '你的食谱，边做边看',
    guides: '操作指南，一步一步来',
    persoReminders: '家里要记得的事',
    get tasks() {
      return `${assistantName()}自动为你做的事`;
    },
    get mails() {
      return `${assistantName()}在你的邮件上自动执行的操作`;
    },
    watches: '你关注的搜索和价格',
    timers: '正在运行的计时器',
    search: '一次搜索整个 Lineup',
    settings: '此设备、你的账户和功能',
  },
  compose: {
    title: '新建',
    reminder: '提醒',
    handoff: '交接给另一台电脑',
    mealPhoto: '餐食照片',
    mealText: '用几个字记录一餐',
    timer: '计时器',
  },
  tabs: '导航',
  backTo: (place: string) => `返回${place}`,
  sidebar: '侧边栏',
  refresh: '刷新',
  search: '在 Lineup 中搜索',
  settings: '设置',
  sync: {
    fresh: (time: string) => `已是最新 · ${time}`,
    offline: (time: string) => `离线 · ${time} 的数据`,
    failed: (time: string) => `同步失败 · ${time}`,
    unpaired: '未配对',
    loading: '正在准备…',
  },
  plainHttp: {
    badge: '未加密',
    detail: '在本地网络上未使用 HTTPS 连接：同一 Wi-Fi 下的人可能看到你的通信内容。不要在共享 Wi-Fi 上这样使用。',
  },
  palette: {
    title: '命令面板',
    placeholder: '查找 PR、提醒、操作…',
    soon: '即将推出：搜索和操作将显示在这里。',
    goTo: (place: string) => `前往${place}`,
  },
  shortcuts: {
    hint: '快捷键：Ctrl K 命令面板，Ctrl 1 2 3 切换空间，Ctrl R 刷新，J K 移动。',
  },
  placeholder: {
    soon: '即将推出。',
    item: (id: string) => `项目：${id}`,
  },
  notFound: '这个页面不存在。',
  backToToday: '返回今天',
};

export const shellCopy = localized({ fr, en, es, zh });
