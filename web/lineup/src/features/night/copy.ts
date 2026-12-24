/**
 * The words of Portrait and Rêves (docs/hub-api.md §21, §22), as the native app says them, one
 * table per language (`shared/i18n.ts`).
 */

import { assistantName, thatAssistant } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

/** The narrow no-break space French puts before ? ! : ; */
const NB = ' ';

const fr = {
  loading: 'Chargement…',
  cancel: 'Annuler',
  save: 'Enregistrer',
  keep: 'Garder',
  drop: 'Écarter',
  reword: 'Reformuler',
  forget: 'Oublier',
  undo: 'Annuler',
  changedElsewhere: `Ça a changé entre-temps${NB}: voici la version à jour.`,
  refused: `Ce texte n’a pas été accepté${NB}: une seule ligne, sans lien, adresse, mot de passe ni clé.`,
  answered: 'Tu as déjà répondu, peut-être depuis un autre appareil.',
  memoryOff: `La mémoire est coupée sur ton hub${NB}: rien ne peut être retenu.`,

  portrait: {
    title: 'Portrait',
    get intro() {
      return `Ce ${thatAssistant()} sait de toi aujourd’hui. Corrige ou fais oublier ce qui ne te ressemble pas.`;
    },
    off: 'Le portrait est coupé sur ton hub.',

    waiting: 'Nouveau portrait à relire',
    written: (when: string) => `Écrit ${when}, d’après tes derniers échanges.`,
    lastNight: 'cette nuit',
    waitingFooter: `Décoche ce qui ne te ressemble pas, reformule une ligne si besoin, puis adopte-le. Tant que tu ne l’as pas adopté, il ne sert à rien.`,
    whatMoved: 'Ce qui change',
    adopt: 'Adopter',
    adoptCount: (kept: number, total: number) => `Adopter ${kept} ${pluralFr(kept, 'ligne', 'lignes')} sur ${total}`,
    refuse: 'Refuser',
    refuseTitle: `Refuser ce portrait${NB}?`,
    refuseMessage: 'Il ne servira pas. Un autre sera proposé la semaine prochaine.',
    adopted: 'Portrait adopté',
    refused: 'Portrait refusé',
    allDropped: `Toutes les lignes sont écartées${NB}: refuse le portrait plutôt.`,

    mine: 'Ton portrait',
    since: (when: string) => `Adopté ${when}`,
    get mineFooter() {
      return `${assistantName()} le relit avant chaque réponse pour mieux te comprendre. Ce que tu dis sur le moment passe toujours avant.`;
    },
    get noPortrait() {
      return `Pas encore de portrait. Une fois par semaine, ${assistantName()} en écrit un d’après vos échanges, et tu le relis avant qu’il serve.`;
    },
    forgetLineTitle: `Oublier cette ligne${NB}?`,
    forgetLineMessage: (text: string) => `« ${text} » sortira de ton portrait.`,
    lineForgotten: 'Ligne oubliée',
    lineReworded: 'Ligne reformulée',
    forgetAll: 'Oublier tout le portrait',
    forgetAllTitle: `Oublier ton portrait${NB}?`,
    forgetAllMessage: 'Il ne servira plus à aucune réponse. Un nouveau portrait à relire, s’il y en a un, reste là.',
    forgotten: 'Portrait oublié',

    memory: 'Retenu sur toi',
    memoryFooter: `Ce que tu as demandé de retenir, dans la discussion ou dans Rêves. Relu avant chaque réponse${NB}; une phrase reformulée compte d’aujourd’hui.`,
    memoryEmpty: 'Rien de retenu pour l’instant. Dis « retiens que… » dans la discussion.',
    memoryUnavailable: 'Ce qui est retenu n’a pas pu être lu pour l’instant. Réessaie dans un moment.',
    factSince: (when: string) => `Retenu ${when}`,
    factUntil: (day: string) => `jusqu’au ${day}`,
    forgetFactTitle: `Oublier cette phrase${NB}?`,
    forgetFactMessage: `Elle ne sera plus retenue${NB}: aucune réponse ne s’en servira.`,
    factForgotten: 'Phrase oubliée',
    factReworded: 'Phrase reformulée',
    searchFacts: 'Chercher dans ce qui est retenu',
    noMatch: 'Rien ne correspond.',
    toKeepLink: (count: number) =>
      count < 2 ? `${count} chose apprise la nuit, à retenir si tu veux` : `${count} choses apprises la nuit, à retenir si tu veux`,

    habits: 'Tes habitudes',
    record: (hits: number, checked: number, days: number) => `Vu juste ${hits} fois sur ${checked} ces ${days} derniers jours`,
    noRecord: `Rien de vérifié pour l’instant${NB}: il faut quelques jours d’échanges.`,
    sure: (hits: number, checked: number) => `Les plus probables${NB}: ${hits} fois sur ${checked}`,
    told: `Ça tombe juste assez souvent${NB}: le briefing du matin s’en sert pour te préparer une réponse.`,
    notTold: 'Le briefing du matin n’en parle pas tant que ça ne tombe pas juste assez souvent.',
    habitsFooter: `Chaque nuit, ce que tu vas sans doute demander le lendemain est noté, puis vérifié la nuit d’après. Ça ne déclenche jamais rien${NB}: ça sert seulement à mieux te répondre.`,
    today: 'Attendu aujourd’hui',
    todayEmpty: 'Rien d’attendu pour aujourd’hui.',
    recent: 'Vérifié les jours d’avant',
    likelihood: (confidence: number): string => (confidence >= 0.7 ? 'Très probable' : confidence >= 0.4 ? 'Probable' : 'Possible'),
    cameTrue: 'C’est arrivé',
    missed: 'Pas arrivé',
    unchecked: 'Pas encore vérifié',
  },

  dreams: {
    title: 'Rêves',
    get intro() {
      return `Ce à quoi ${assistantName()} a repensé pendant la nuit, à partir de ta journée, et ce que tu peux en faire. Tu peux ne rien répondre.`;
    },
    off: 'Les rêves sont coupés sur ton hub.',
    lastNightEmpty: 'Rien cette nuit qui valait d’être raconté.',
    get empty() {
      return `Pas encore de rêve. Chaque nuit, ${assistantName()} repense à ta journée${NB}; quand il en ressort quelque chose d’utile, ça arrive ici et dans le briefing du matin.`;
    },
    get footer() {
      return `Rien ne se fait tout seul. Ce que tu retiens apparaît dans Portrait, sous « Retenu sur toi ».`;
    },
    useful: 'Utile',
    notUseful: 'Pas utile',
    notedUseful: 'Noté utile',
    notedNotUseful: 'Noté pas utile',
    usefulNote: 'Sert seulement à orienter ses prochaines nuits.',
    dream: 'Le rêve',
    told: (when: string, time: string) => `Raconté ${when} à ${time}`,
    notTold: 'Pas encore raconté',
    proposal: 'Une proposition',
    toReminder: 'En faire un rappel',
    facts: 'Appris sur toi',
    retain: 'Retenir',
    noNeed: 'Pas besoin',
    get retainNote() {
      return `${assistantName()} s’en souviendra à chaque demande.`;
    },
    idea: 'Une idée pour toi',
    ideaTaken: 'Tu l’as reprise dans la journée.',
    ideaNotTaken: 'Tu ne l’as pas reprise dans la journée.',
    dreamKept: 'Rêve noté utile',
    dreamDropped: 'Rêve noté pas utile',
    ideaKept: 'Idée notée utile',
    ideaDropped: 'Idée notée pas utile',
    factKept: 'Retenu',
    factDropped: 'Pas retenu',
  },
};

const en: typeof fr = {
  loading: 'Loading…',
  cancel: 'Cancel',
  save: 'Save',
  keep: 'Keep',
  drop: 'Leave out',
  reword: 'Reword',
  forget: 'Forget',
  undo: 'Undo',
  changedElsewhere: 'This changed in the meantime: here is the latest version.',
  refused: 'This text wasn’t accepted: one line only, with no link, address, password or key.',
  answered: 'You already answered, perhaps from another device.',
  memoryOff: 'Memory is off on your hub: nothing can be kept.',

  portrait: {
    title: 'Portrait',
    get intro() {
      return `What ${assistantName()} knows about you today. Correct or have it forget what doesn’t sound like you.`;
    },
    off: 'The portrait is off on your hub.',

    waiting: 'New portrait to read',
    written: (when: string) => `Written ${when}, from your latest conversations.`,
    lastNight: 'last night',
    waitingFooter: 'Leave out what doesn’t sound like you, reword a line if needed, then adopt it. Until you adopt it, it isn’t used.',
    whatMoved: 'What changes',
    adopt: 'Adopt',
    adoptCount: (kept: number, total: number) => `Adopt ${kept} of ${total} ${pluralEn(total, 'line', 'lines')}`,
    refuse: 'Refuse',
    refuseTitle: 'Refuse this portrait?',
    refuseMessage: 'It won’t be used. Another one will be offered next week.',
    adopted: 'Portrait adopted',
    refused: 'Portrait refused',
    allDropped: 'Every line is left out: refuse the portrait instead.',

    mine: 'Your portrait',
    since: (when: string) => `Adopted ${when}`,
    get mineFooter() {
      return `${assistantName()} reads it before every answer to understand you better. What you say in the moment always comes first.`;
    },
    get noPortrait() {
      return `No portrait yet. Once a week, ${assistantName()} writes one from your conversations, and you read it before it’s used.`;
    },
    forgetLineTitle: 'Forget this line?',
    forgetLineMessage: (text: string) => `“${text}” will leave your portrait.`,
    lineForgotten: 'Line forgotten',
    lineReworded: 'Line reworded',
    forgetAll: 'Forget the whole portrait',
    forgetAllTitle: 'Forget your portrait?',
    forgetAllMessage: 'It won’t be used for any answer again. A new portrait to read, if there is one, stays.',
    forgotten: 'Portrait forgotten',

    memory: 'Kept about you',
    memoryFooter: 'What you asked to keep, in the chat or in Dreams. Read before every answer; a reworded sentence counts from today.',
    memoryEmpty: 'Nothing kept yet. Say “remember that…” in the chat.',
    memoryUnavailable: 'What is kept couldn’t be read for now. Try again in a moment.',
    factSince: (when: string) => `Kept ${when}`,
    factUntil: (day: string) => `until ${day}`,
    forgetFactTitle: 'Forget this sentence?',
    forgetFactMessage: 'It will no longer be kept: no answer will use it.',
    factForgotten: 'Sentence forgotten',
    factReworded: 'Sentence reworded',
    searchFacts: 'Search what is kept',
    noMatch: 'Nothing matches.',
    toKeepLink: (count: number) => `${count} ${pluralEn(count, 'thing', 'things')} learned at night, to keep if you like`,

    habits: 'Your habits',
    record: (hits: number, checked: number, days: number) =>
      `Right ${hits} ${pluralEn(hits, 'time', 'times')} out of ${checked} over the last ${days} days`,
    noRecord: 'Nothing checked yet: it takes a few days of conversations.',
    sure: (hits: number, checked: number) => `The most likely: ${hits} out of ${checked}`,
    told: 'Right often enough: the morning briefing uses it to prepare an answer for you.',
    notTold: 'The morning briefing doesn’t mention it until it’s right often enough.',
    habitsFooter:
      'Every night, what you’ll probably ask the next day is noted, then checked the night after. It never triggers anything: it only helps answer you better.',
    today: 'Expected today',
    todayEmpty: 'Nothing expected for today.',
    recent: 'Checked on the days before',
    likelihood: (confidence: number) => (confidence >= 0.7 ? 'Very likely' : confidence >= 0.4 ? 'Likely' : 'Possible'),
    cameTrue: 'It happened',
    missed: 'Didn’t happen',
    unchecked: 'Not checked yet',
  },

  dreams: {
    title: 'Dreams',
    get intro() {
      return `What ${assistantName()} thought about during the night, from your day, and what you can do with it. You don’t have to answer.`;
    },
    off: 'Dreams are off on your hub.',
    lastNightEmpty: 'Nothing last night worth telling.',
    get empty() {
      return `No dreams yet. Every night, ${assistantName()} thinks back over your day; when something useful comes out of it, it shows up here and in the morning briefing.`;
    },
    get footer() {
      return 'Nothing happens on its own. What you keep shows up in Portrait, under “Kept about you”.';
    },
    useful: 'Useful',
    notUseful: 'Not useful',
    notedUseful: 'Marked useful',
    notedNotUseful: 'Marked not useful',
    usefulNote: 'Only used to steer its next nights.',
    dream: 'The dream',
    told: (when: string, time: string) => `Told ${when} at ${time}`,
    notTold: 'Not told yet',
    proposal: 'A suggestion',
    toReminder: 'Make it a reminder',
    facts: 'Learned about you',
    retain: 'Keep',
    noNeed: 'No need',
    get retainNote() {
      return `${assistantName()} will remember it with every request.`;
    },
    idea: 'An idea for you',
    ideaTaken: 'You took it up during the day.',
    ideaNotTaken: 'You didn’t take it up during the day.',
    dreamKept: 'Dream marked useful',
    dreamDropped: 'Dream marked not useful',
    ideaKept: 'Idea marked useful',
    ideaDropped: 'Idea marked not useful',
    factKept: 'Kept',
    factDropped: 'Not kept',
  },
};

const es: typeof fr = {
  loading: 'Cargando…',
  cancel: 'Cancelar',
  save: 'Guardar',
  keep: 'Conservar',
  drop: 'Descartar',
  reword: 'Reformular',
  forget: 'Olvidar',
  undo: 'Deshacer',
  changedElsewhere: 'Esto cambió mientras tanto: esta es la versión actualizada.',
  refused: 'Este texto no se aceptó: una sola línea, sin enlace, dirección, contraseña ni clave.',
  answered: 'Ya respondiste, quizá desde otro dispositivo.',
  memoryOff: 'La memoria está desactivada en tu hub: no se puede recordar nada.',

  portrait: {
    title: 'Retrato',
    get intro() {
      return `Lo que ${assistantName()} sabe de ti hoy. Corrige o haz olvidar lo que no se parece a ti.`;
    },
    off: 'El retrato está desactivado en tu hub.',

    waiting: 'Nuevo retrato por revisar',
    written: (when: string) => `Escrito ${when}, a partir de tus últimas conversaciones.`,
    lastNight: 'anoche',
    waitingFooter:
      'Desmarca lo que no se parezca a ti, reformula una línea si hace falta y luego adóptalo. Mientras no lo adoptes, no se usa.',
    whatMoved: 'Lo que cambia',
    adopt: 'Adoptar',
    adoptCount: (kept: number, total: number) => `Adoptar ${kept} de ${total} ${pluralEs(total, 'línea', 'líneas')}`,
    refuse: 'Rechazar',
    refuseTitle: '¿Rechazar este retrato?',
    refuseMessage: 'No se usará. La semana que viene se propondrá otro.',
    adopted: 'Retrato adoptado',
    refused: 'Retrato rechazado',
    allDropped: 'Todas las líneas están descartadas: mejor rechaza el retrato.',

    mine: 'Tu retrato',
    since: (when: string) => `Adoptado ${when}`,
    get mineFooter() {
      return `${assistantName()} lo relee antes de cada respuesta para entenderte mejor. Lo que dices en el momento siempre va primero.`;
    },
    get noPortrait() {
      return `Aún no hay retrato. Una vez por semana, ${assistantName()} escribe uno a partir de vuestras conversaciones, y tú lo revisas antes de que se use.`;
    },
    forgetLineTitle: '¿Olvidar esta línea?',
    forgetLineMessage: (text: string) => `«${text}» saldrá de tu retrato.`,
    lineForgotten: 'Línea olvidada',
    lineReworded: 'Línea reformulada',
    forgetAll: 'Olvidar todo el retrato',
    forgetAllTitle: '¿Olvidar tu retrato?',
    forgetAllMessage: 'Ya no se usará en ninguna respuesta. Si hay un retrato nuevo por revisar, se queda.',
    forgotten: 'Retrato olvidado',

    memory: 'Recordado sobre ti',
    memoryFooter:
      'Lo que pediste recordar, en el chat o en Sueños. Se relee antes de cada respuesta; una frase reformulada cuenta desde hoy.',
    memoryEmpty: 'Aún no hay nada recordado. Di «recuerda que…» en el chat.',
    memoryUnavailable: 'Por ahora no se ha podido leer lo recordado. Vuelve a intentarlo en un momento.',
    factSince: (when: string) => `Recordado ${when}`,
    factUntil: (day: string) => `hasta el ${day}`,
    forgetFactTitle: '¿Olvidar esta frase?',
    forgetFactMessage: 'Ya no se recordará: ninguna respuesta la usará.',
    factForgotten: 'Frase olvidada',
    factReworded: 'Frase reformulada',
    searchFacts: 'Buscar en lo recordado',
    noMatch: 'Nada coincide.',
    toKeepLink: (count: number) =>
      `${count} ${pluralEs(count, 'cosa aprendida', 'cosas aprendidas')} por la noche, para recordar si quieres`,

    habits: 'Tus hábitos',
    record: (hits: number, checked: number, days: number) => `Aciertos: ${hits} de ${checked} en los últimos ${days} días`,
    noRecord: 'Aún no se ha comprobado nada: hacen falta unos días de conversaciones.',
    sure: (hits: number, checked: number) => `Los más probables: ${hits} de ${checked}`,
    told: 'Acierta con suficiente frecuencia: el informe de la mañana lo usa para prepararte una respuesta.',
    notTold: 'El informe de la mañana no lo menciona hasta que acierte con suficiente frecuencia.',
    habitsFooter:
      'Cada noche se anota lo que probablemente pedirás al día siguiente, y se comprueba la noche después. Nunca desencadena nada: solo sirve para responderte mejor.',
    today: 'Previsto para hoy',
    todayEmpty: 'Nada previsto para hoy.',
    recent: 'Comprobado los días anteriores',
    likelihood: (confidence: number) => (confidence >= 0.7 ? 'Muy probable' : confidence >= 0.4 ? 'Probable' : 'Posible'),
    cameTrue: 'Ocurrió',
    missed: 'No ocurrió',
    unchecked: 'Aún sin comprobar',
  },

  dreams: {
    title: 'Sueños',
    get intro() {
      return `En lo que ${assistantName()} pensó durante la noche a partir de tu día, y lo que puedes hacer con ello. No hace falta que respondas.`;
    },
    off: 'Los sueños están desactivados en tu hub.',
    lastNightEmpty: 'Nada anoche que valiera la pena contar.',
    get empty() {
      return `Aún no hay sueños. Cada noche, ${assistantName()} repasa tu día; cuando sale algo útil, aparece aquí y en el informe de la mañana.`;
    },
    get footer() {
      return 'Nada se hace solo. Lo que recuerdas aparece en Retrato, en «Recordado sobre ti».';
    },
    useful: 'Útil',
    notUseful: 'No útil',
    notedUseful: 'Marcado como útil',
    notedNotUseful: 'Marcado como no útil',
    usefulNote: 'Solo sirve para orientar sus próximas noches.',
    dream: 'El sueño',
    told: (when: string, time: string) => `Contado ${when} a las ${time}`,
    notTold: 'Aún sin contar',
    proposal: 'Una propuesta',
    toReminder: 'Convertir en recordatorio',
    facts: 'Aprendido sobre ti',
    retain: 'Recordar',
    noNeed: 'No hace falta',
    get retainNote() {
      return `${assistantName()} lo recordará en cada petición.`;
    },
    idea: 'Una idea para ti',
    ideaTaken: 'La retomaste durante el día.',
    ideaNotTaken: 'No la retomaste durante el día.',
    dreamKept: 'Sueño marcado como útil',
    dreamDropped: 'Sueño marcado como no útil',
    ideaKept: 'Idea marcada como útil',
    ideaDropped: 'Idea marcada como no útil',
    factKept: 'Recordado',
    factDropped: 'No recordado',
  },
};

const zh: typeof fr = {
  loading: '正在加载…',
  cancel: '取消',
  save: '保存',
  keep: '保留',
  drop: '剔除',
  reword: '改写',
  forget: '忘记',
  undo: '撤销',
  changedElsewhere: '这期间已有更改：这是最新版本。',
  refused: '这段文字未被接受：只能有一行，不能包含链接、地址、密码或密钥。',
  answered: '你已经回应过了，可能是在另一台设备上。',
  memoryOff: '你的 hub 已关闭记忆：无法记住任何内容。',

  portrait: {
    title: '画像',
    get intro() {
      return `${assistantName()} 目前对你的了解。修正或让它忘记不像你的内容。`;
    },
    off: '你的 hub 已关闭画像。',

    waiting: '待审阅的新画像',
    written: (when: string) => `写于${when}，基于你们最近的对话。`,
    lastNight: '昨晚',
    waitingFooter: '取消勾选不像你的内容，必要时改写某一行，然后采用。在你采用之前，它不会被使用。',
    whatMoved: '变化',
    adopt: '采用',
    adoptCount: (kept: number, total: number) => `采用 ${total} 行中的 ${kept} 行`,
    refuse: '拒绝',
    refuseTitle: '拒绝这份画像？',
    refuseMessage: '它不会被使用。下周会再提供一份。',
    adopted: '画像已采用',
    refused: '画像已拒绝',
    allDropped: '所有行都已剔除：不如直接拒绝这份画像。',

    mine: '你的画像',
    since: (when: string) => `采用于${when}`,
    get mineFooter() {
      return `${assistantName()} 每次回答前都会重读它，以便更好地理解你。你当下说的话始终优先。`;
    },
    get noPortrait() {
      return `还没有画像。${assistantName()} 每周会根据你们的对话写一份，你看过之后才会使用。`;
    },
    forgetLineTitle: '忘记这一行？',
    forgetLineMessage: (text: string) => `“${text}”将从你的画像中移除。`,
    lineForgotten: '已忘记这一行',
    lineReworded: '这一行已改写',
    forgetAll: '忘记整个画像',
    forgetAllTitle: '忘记你的画像？',
    forgetAllMessage: '它不会再用于任何回答。如果有待审阅的新画像，会保留。',
    forgotten: '画像已忘记',

    memory: '关于你的记忆',
    memoryFooter: '你在聊天或梦境中要求记住的内容。每次回答前都会重读；改写过的句子从今天起算。',
    memoryEmpty: '还没有记住任何内容。在聊天中说“记住……”。',
    memoryUnavailable: '暂时无法读取记住的内容。稍后再试。',
    factSince: (when: string) => `记住于${when}`,
    factUntil: (day: string) => `直到 ${day}`,
    forgetFactTitle: '忘记这句话？',
    forgetFactMessage: '它将不再被记住：任何回答都不会再用到它。',
    factForgotten: '已忘记这句话',
    factReworded: '这句话已改写',
    searchFacts: '搜索记住的内容',
    noMatch: '没有匹配的内容。',
    toKeepLink: (count: number) => `夜里了解到 ${count} 件事，想记住就留下`,

    habits: '你的习惯',
    record: (hits: number, checked: number, days: number) => `最近 ${days} 天：${checked} 次中猜中 ${hits} 次`,
    noRecord: '还没有核对任何内容：需要几天的对话。',
    sure: (hits: number, checked: number) => `最可能的：${checked} 次中猜中 ${hits} 次`,
    told: '猜中得足够频繁：早间简报会用它为你准备回答。',
    notTold: '在猜中得足够频繁之前，早间简报不会提到它。',
    habitsFooter: '每天夜里，会记下你第二天可能会问的事，并在下一晚核对。它从不触发任何操作：只是为了更好地回答你。',
    today: '今天预计',
    todayEmpty: '今天没有预计的事。',
    recent: '前几天的核对',
    likelihood: (confidence: number) => (confidence >= 0.7 ? '很可能' : confidence >= 0.4 ? '比较可能' : '有可能'),
    cameTrue: '已发生',
    missed: '未发生',
    unchecked: '尚未核对',
  },

  dreams: {
    title: '梦境',
    get intro() {
      return `${assistantName()} 夜里根据你的一天想到的内容，以及你可以怎么用。你可以不回应。`;
    },
    off: '你的 hub 已关闭梦境。',
    lastNightEmpty: '昨晚没有值得讲的内容。',
    get empty() {
      return `还没有梦境。每天夜里，${assistantName()} 会回顾你的一天；有用的内容会出现在这里和早间简报中。`;
    },
    get footer() {
      return '不会自动执行任何操作。你选择记住的内容会出现在“画像”的“关于你的记忆”下。';
    },
    useful: '有用',
    notUseful: '没用',
    notedUseful: '已标为有用',
    notedNotUseful: '已标为没用',
    usefulNote: '只用于引导它之后几晚的思考。',
    dream: '梦境',
    told: (when: string, time: string) => `讲述于${when} ${time}`,
    notTold: '尚未讲述',
    proposal: '一个提议',
    toReminder: '设为提醒',
    facts: '关于你的新认识',
    retain: '记住',
    noNeed: '不需要',
    get retainNote() {
      return `${assistantName()} 每次处理请求时都会记得。`;
    },
    idea: '给你的一个点子',
    ideaTaken: '你白天采纳了它。',
    ideaNotTaken: '你白天没有采纳它。',
    dreamKept: '梦境已标为有用',
    dreamDropped: '梦境已标为没用',
    ideaKept: '点子已标为有用',
    ideaDropped: '点子已标为没用',
    factKept: '已记住',
    factDropped: '未记住',
  },
};

export const nightCopy = localized({ fr, en, es, zh });

// One part each, for the screens that only read it: a module-level `nightCopy.x` would keep the
// language of the first read.
export const portraitCopy = localized({ fr: fr.portrait, en: en.portrait, es: es.portrait, zh: zh.portrait });
export const dreamsCopy = localized({ fr: fr.dreams, en: en.dreams, es: es.dreams, zh: zh.dreams });
