/** The words of Handoffs (the native `Handoffs.xcstrings`). */

import { assistantName } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const NNBSP = ' ';

const fr = {
  title: 'Handoffs',
  new: 'Nouveau handoff',
  empty: 'Aucun handoff.',
  count: (n: number) => `${n} ${pluralFr(n, 'handoff', 'handoffs')}`,
  iphone: 'l’iPhone',

  section: {
    forYou: 'À toi',
    open: 'Ouverts',
    closed: 'Terminés',
  },
  group: {
    general: 'Général',
  },

  dates: {
    today: 'aujourd’hui',
    tomorrow: 'demain',
    yesterday: 'hier',
    dayTime: (day: string, time: string) => `${day} ${time}`,
    dateAt: (day: string, time: string) => `${day} à ${time}`,
  },

  row: {
    from: (machine: string) => `de ${machine}`,
    for: (machine: string) => `pour ${machine}`,
    runsOn: (machine: string) => `s’exécute seul sur ${machine}`,
    runsAlone: 's’exécute seul',
    toSign: (machine: string) => `À approuver sur ${machine}`,
  },

  status: {
    queued: 'En attente',
    running: 'En cours',
    done: 'Terminé',
    needsYou: 'Attend ta réponse',
    failed: 'Échoué',
    scheduled: (when: string) => `Prévu ${when}`,
    closedDone: 'Terminé',
    canceled: 'Annulé',
    pickUp: 'À reprendre',
  },

  state: {
    open: 'Ouvert',
    openDetail: `À reprendre dans une session sur un ordinateur${NNBSP}:`,
    fromElsewhere: (machine: string) => `À reprendre, écrit sur ${machine}`,
    fromElsewhereDetail: `Reprends-le dans une session sur un ordinateur${NNBSP}:`,
    running: (machine: string) => `En cours sur ${machine}`,
    since: (when: string) => `Lancé ${when}`,
    needsYou: (machine: string) => `Sur ${machine}, attend ta réponse`,
    needsYouDetail: `Le run s’est arrêté sur une question. Réponds en bas${NNBSP}: ta réponse est ajoutée à la note.`,
    failed: (machine: string) => `Échoué sur ${machine}`,
    failedDetail: `Lis le rapport, puis réponds en bas${NNBSP}: ta réponse est ajoutée à la note.`,
    approveFirst: (machine: string) => `Approuve d’abord ce handoff sur ${machine}`,
    approveWhy: 'Lineup ne lance que les notes que tu as approuvées sur cet ordinateur.',
    approveSteps: (machine: string) => ['Relis la note ci-dessous.', `Sur ${machine}, lance cette commande${NNBSP}:`],
    approveThen: 'Réponds depuis cet ordinateur\u202f: le run repart.',
    done: (machine: string) => `Terminé sur ${machine}`,
    ended: (when: string) => `Rapport rendu ${when}`,
    queued: (machine: string) => `En attente de ${machine}`,
    queuedDetail: 'Il part dès que l’ordinateur se synchronise.',
    scheduled: (machine: string, when: string) => `Prévu sur ${machine} ${when}`,
    closedDone: 'Terminé',
    canceled: 'Annulé',
    closedAt: (when: string) => `Fermé ${when}`,
    get sendingToAssistant() {
      return `Envoi à ${assistantName()}…`;
    },
    sentToAssistant: (job: string) => `Envoyé à ${assistantName()} · job ${job}`,
  },

  chip: {
    from: (machine: string) => `De ${machine}`,
    written: (when: string) => `Écrit le ${when}`,
    repo: (repo: string) => `Dépôt ${repo}`,
    branch: (branch: string) => `Branche ${branch}`,
    runsOn: (machine: string) => `S’exécute sur ${machine}`,
    for: (machine: string) => `Pour ${machine}`,
    signed: 'Signé',
  },

  scope: {
    read: 'Lit seulement, ne change rien',
    review: 'Lit et publie une revue',
    edit: 'Peut modifier les fichiers',
    push: 'Peut modifier et pousser le code',
  },

  detail: {
    runsAloneNote: `Ce handoff s’exécute seul sur un ordinateur${NNBSP}: il se change là-bas.`,
    deleted: 'Ce handoff a été supprimé.',
    report: (machine: string) => `Rapport de ${machine}`,
    reportEmpty: 'Rapport vide.',
    reply: 'Ta réponse',
    replies: 'Réponses',
    actions: 'Actions du handoff',
  },

  action: {
    done: 'Terminer',
    cancel: 'Annuler le handoff',
    cancelShort: 'Annuler',
    restore: 'Restaurer',
    delete: 'Supprimer le handoff',
    deleteShort: 'Supprimer',
    edit: 'Modifier',
    reply: 'Répondre',
    readReport: 'Lire le rapport',
    copyCommand: 'Copier la commande de reprise',
    copyApproval: 'Copier la commande',
    get sendToAssistant() {
      return `Envoyer à ${assistantName()}`;
    },
    more: 'Plus',
  },

  guard: {
    cancelTitle: `Annuler le handoff${NNBSP}?`,
    cancelMessage: (machine: string) => `Ce handoff tourne (ou va tourner) sur ${machine}. L’annuler n’arrête pas un run déjà lancé.`,
    cancelAction: 'Annuler quand même',
    cancelKeep: 'Garder',
    deleteTitle: `Supprimer le handoff${NNBSP}?`,
    deleteMessage: (machine: string) => `Ce handoff tourne (ou va tourner) sur ${machine}. Le supprimer n’arrête pas un run déjà lancé.`,
    deleteAction: 'Supprimer quand même',
    deleteKeep: 'Annuler',
  },

  reply: {
    placeholder: 'Répondre…',
    label: (machine: string) => `Réponse pour ${machine}`,
    send: 'Envoyer la réponse',
    footnote: `Ta réponse est ajoutée à la note, mais ne relance pas le run${NNBSP}: approuve la note sur un ordinateur, puis réponds de là-bas.`,
    oneLine: 'La réponse est envoyée sur une seule ligne.',
    add: 'Ajouter à la note',
    addAnyway: 'Ajouter un mot quand même',
  },

  assistant: {
    get needsRepo() {
      return `Ce handoff ne nomme aucun dépôt GitHub${NNBSP}: ${assistantName()} ne peut pas le lancer.`;
    },
    jobsOff: 'Les jobs de code sont coupés sur le serveur.',
    tooLong: `Trop long pour un job${NNBSP}: raccourcis l’objectif ou les prochaines étapes.`,
  },

  form: {
    title: 'Titre',
    repo: 'Dépôt',
    repoPrompt: 'propriétaire/nom',
    repoNone: 'Aucun',
    repoSuggestions: 'Dépôts connus',
    branch: 'Branche',
    branchPrompt: 'facultatif',
    space: 'Espace',
    goal: 'Objectif',
    goalPrompt: 'Ce qu’il faut obtenir',
    where: 'Où ça en est',
    wherePrompt: 'Facultatif',
    next: 'Prochaines étapes',
    nextPrompt: 'Une étape par ligne',
    body: 'Texte',
    monospaced: 'Police à chasse fixe',
    monospacedShort: 'Chasse fixe',
    create: 'Créer le handoff',
    save: 'Enregistrer',
    cancel: 'Annuler',
    footnote: `Écrit depuis l’app, non signé${NNBSP}: il ne s’exécute jamais seul.`,
    counter: (count: string, limit: string) => `${count} / ${limit}`,
    errorTitle: 'Il faut un titre.',
    errorRepo: 'Le dépôt s’écrit propriétaire/nom.',
    errorGoal: 'Il faut un objectif.',
    errorNext: 'Il faut au moins une prochaine étape.',
    editTitle: 'Modifier le handoff',
    currentVersion: 'Dernière version',
    discardTitle: `Abandonner les modifications${NNBSP}?`,
    discardConfirm: 'Abandonner',
    discardKeep: 'Continuer la saisie',
  },

  toast: {
    done: 'Handoff terminé',
    canceled: 'Handoff annulé',
    restored: 'Handoff restauré',
    deleted: 'Handoff supprimé',
    created: 'Handoff créé',
    saved: 'Handoff enregistré',
    replied: 'Réponse ajoutée à la note',
    commandCopied: 'Commande copiée',
    sentToAssistant: (job: string) => `${assistantName()} lance le job ${job}`,
    alreadySentToAssistant: (job: string) => `${assistantName()} a déjà le job ${job}`,
    undo: 'Annuler',
  },
};

const en: typeof fr = {
  title: 'Handoffs',
  new: 'New handoff',
  empty: 'No handoffs.',
  count: (n: number) => `${n} ${pluralEn(n, 'handoff', 'handoffs')}`,
  iphone: 'the iPhone',

  section: {
    forYou: 'Needs you',
    open: 'Open',
    closed: 'Closed',
  },
  group: {
    general: 'General',
  },

  dates: {
    today: 'today',
    tomorrow: 'tomorrow',
    yesterday: 'yesterday',
    dayTime: (day: string, time: string) => `${day} ${time}`,
    dateAt: (day: string, time: string) => `${day} at ${time}`,
  },

  row: {
    from: (machine: string) => `from ${machine}`,
    for: (machine: string) => `for ${machine}`,
    runsOn: (machine: string) => `runs by itself on ${machine}`,
    runsAlone: 'runs by itself',
    toSign: (machine: string) => `To approve on ${machine}`,
  },

  status: {
    queued: 'Waiting',
    running: 'Running',
    done: 'Done',
    needsYou: 'Waiting for your answer',
    failed: 'Failed',
    scheduled: (when: string) => `Scheduled ${when}`,
    closedDone: 'Done',
    canceled: 'Cancelled',
    pickUp: 'To pick up',
  },

  state: {
    open: 'Open',
    openDetail: 'To pick up in a session on a computer:',
    fromElsewhere: (machine: string) => `To pick up, written on ${machine}`,
    fromElsewhereDetail: 'Pick it up in a session on a computer:',
    running: (machine: string) => `Running on ${machine}`,
    since: (when: string) => `Started ${when}`,
    needsYou: (machine: string) => `On ${machine}, waiting for your answer`,
    needsYouDetail: 'The run stopped on a question. Answer below: your answer is added to the note.',
    failed: (machine: string) => `Failed on ${machine}`,
    failedDetail: 'Read the report, then answer below: your answer is added to the note.',
    approveFirst: (machine: string) => `Approve this on ${machine} first`,
    approveWhy: 'Lineup only runs notes you approved on that computer.',
    approveSteps: (machine: string) => ['Read the note below.', `On ${machine}, run this command:`],
    approveThen: 'Answer from that computer: the run starts again.',
    done: (machine: string) => `Done on ${machine}`,
    ended: (when: string) => `Reported ${when}`,
    queued: (machine: string) => `Waiting for ${machine}`,
    queuedDetail: 'It starts as soon as the computer syncs.',
    scheduled: (machine: string, when: string) => `Scheduled on ${machine} ${when}`,
    closedDone: 'Done',
    canceled: 'Cancelled',
    closedAt: (when: string) => `Closed ${when}`,
    get sendingToAssistant() {
      return `Sending to ${assistantName()}…`;
    },
    sentToAssistant: (job: string) => `Sent to ${assistantName()} · job ${job}`,
  },

  chip: {
    from: (machine: string) => `From ${machine}`,
    written: (when: string) => `Written on ${when}`,
    repo: (repo: string) => `Repo ${repo}`,
    branch: (branch: string) => `Branch ${branch}`,
    runsOn: (machine: string) => `Runs on ${machine}`,
    for: (machine: string) => `For ${machine}`,
    signed: 'Signed',
  },

  scope: {
    read: 'Only reads, changes nothing',
    review: 'Reads and posts a review',
    edit: 'Can change files',
    push: 'Can change and push code',
  },

  detail: {
    runsAloneNote: 'This handoff runs by itself on a computer: it’s changed there.',
    deleted: 'This handoff was deleted.',
    report: (machine: string) => `Report from ${machine}`,
    reportEmpty: 'Empty report.',
    reply: 'Your answer',
    replies: 'Answers',
    actions: 'Handoff actions',
  },

  action: {
    done: 'Mark as done',
    cancel: 'Cancel handoff',
    cancelShort: 'Cancel',
    restore: 'Restore',
    delete: 'Delete handoff',
    deleteShort: 'Delete',
    edit: 'Edit',
    reply: 'Answer',
    readReport: 'Read the report',
    copyCommand: 'Copy the pick-up command',
    copyApproval: 'Copy command',
    get sendToAssistant() {
      return `Send to ${assistantName()}`;
    },
    more: 'More',
  },

  guard: {
    cancelTitle: 'Cancel the handoff?',
    cancelMessage: (machine: string) => `This handoff runs (or will run) on ${machine}. Cancelling it doesn’t stop a run already started.`,
    cancelAction: 'Cancel anyway',
    cancelKeep: 'Keep',
    deleteTitle: 'Delete the handoff?',
    deleteMessage: (machine: string) => `This handoff runs (or will run) on ${machine}. Deleting it doesn’t stop a run already started.`,
    deleteAction: 'Delete anyway',
    deleteKeep: 'Cancel',
  },

  reply: {
    placeholder: 'Answer…',
    label: (machine: string) => `Answer for ${machine}`,
    send: 'Send the answer',
    footnote: 'Your answer is added to the note, but does not start the run again: approve the note on a computer, then answer from there.',
    oneLine: 'The answer is sent on a single line.',
    add: 'Add to the note',
    addAnyway: 'Add a note anyway',
  },

  assistant: {
    get needsRepo() {
      return `This handoff names no GitHub repo: ${assistantName()} can’t start it.`;
    },
    jobsOff: 'Code jobs are turned off on the server.',
    tooLong: 'Too long for a job: shorten the goal or the next steps.',
  },

  form: {
    title: 'Title',
    repo: 'Repo',
    repoPrompt: 'owner/name',
    repoNone: 'None',
    repoSuggestions: 'Known repos',
    branch: 'Branch',
    branchPrompt: 'optional',
    space: 'Space',
    goal: 'Goal',
    goalPrompt: 'What it should achieve',
    where: 'Where it stands',
    wherePrompt: 'Optional',
    next: 'Next steps',
    nextPrompt: 'One step per line',
    body: 'Text',
    monospaced: 'Monospaced font',
    monospacedShort: 'Monospaced',
    create: 'Create handoff',
    save: 'Save',
    cancel: 'Cancel',
    footnote: 'Written from the app, not signed: it never runs by itself.',
    counter: (count: string, limit: string) => `${count} / ${limit}`,
    errorTitle: 'A title is needed.',
    errorRepo: 'Write the repo as owner/name.',
    errorGoal: 'A goal is needed.',
    errorNext: 'At least one next step is needed.',
    editTitle: 'Edit handoff',
    currentVersion: 'Latest version',
    discardTitle: 'Discard your changes?',
    discardConfirm: 'Discard',
    discardKeep: 'Keep editing',
  },

  toast: {
    done: 'Handoff done',
    canceled: 'Handoff cancelled',
    restored: 'Handoff restored',
    deleted: 'Handoff deleted',
    created: 'Handoff created',
    saved: 'Handoff saved',
    replied: 'Answer added to the note',
    commandCopied: 'Command copied',
    sentToAssistant: (job: string) => `${assistantName()} is starting job ${job}`,
    alreadySentToAssistant: (job: string) => `${assistantName()} already has job ${job}`,
    undo: 'Undo',
  },
};

const es: typeof fr = {
  title: 'Handoffs',
  new: 'Nuevo handoff',
  empty: 'Ningún handoff.',
  count: (n: number) => `${n} ${pluralEs(n, 'handoff', 'handoffs')}`,
  iphone: 'el iPhone',

  section: {
    forYou: 'Te necesitan',
    open: 'Abiertos',
    closed: 'Terminados',
  },
  group: {
    general: 'General',
  },

  dates: {
    today: 'hoy',
    tomorrow: 'mañana',
    yesterday: 'ayer',
    dayTime: (day: string, time: string) => `${day} ${time}`,
    dateAt: (day: string, time: string) => `${day} a las ${time}`,
  },

  row: {
    from: (machine: string) => `de ${machine}`,
    for: (machine: string) => `para ${machine}`,
    runsOn: (machine: string) => `se ejecuta solo en ${machine}`,
    runsAlone: 'se ejecuta solo',
    toSign: (machine: string) => `Por aprobar en ${machine}`,
  },

  status: {
    queued: 'En espera',
    running: 'En curso',
    done: 'Terminado',
    needsYou: 'Espera tu respuesta',
    failed: 'Fallido',
    scheduled: (when: string) => `Programado ${when}`,
    closedDone: 'Terminado',
    canceled: 'Cancelado',
    pickUp: 'Por retomar',
  },

  state: {
    open: 'Abierto',
    openDetail: 'Para retomar en una sesión en un ordenador:',
    fromElsewhere: (machine: string) => `Para retomar, escrito en ${machine}`,
    fromElsewhereDetail: 'Retómalo en una sesión en un ordenador:',
    running: (machine: string) => `En curso en ${machine}`,
    since: (when: string) => `Iniciado ${when}`,
    needsYou: (machine: string) => `En ${machine}, espera tu respuesta`,
    needsYouDetail: 'La ejecución se detuvo en una pregunta. Responde abajo: tu respuesta se añade a la nota.',
    failed: (machine: string) => `Falló en ${machine}`,
    failedDetail: 'Lee el informe y luego responde abajo: tu respuesta se añade a la nota.',
    approveFirst: (machine: string) => `Apruébalo primero en ${machine}`,
    approveWhy: 'Lineup solo ejecuta las notas que aprobaste en ese ordenador.',
    approveSteps: (machine: string) => ['Relee la nota de abajo.', `En ${machine}, ejecuta este comando:`],
    approveThen: 'Responde desde ese ordenador: la ejecución vuelve a arrancar.',
    done: (machine: string) => `Terminado en ${machine}`,
    ended: (when: string) => `Informe entregado ${when}`,
    queued: (machine: string) => `Esperando a ${machine}`,
    queuedDetail: 'Arranca en cuanto el ordenador se sincroniza.',
    scheduled: (machine: string, when: string) => `Programado en ${machine} ${when}`,
    closedDone: 'Terminado',
    canceled: 'Cancelado',
    closedAt: (when: string) => `Cerrado ${when}`,
    get sendingToAssistant() {
      return `Enviando a ${assistantName()}…`;
    },
    sentToAssistant: (job: string) => `Enviado a ${assistantName()} · job ${job}`,
  },

  chip: {
    from: (machine: string) => `De ${machine}`,
    written: (when: string) => `Escrito el ${when}`,
    repo: (repo: string) => `Repositorio ${repo}`,
    branch: (branch: string) => `Rama ${branch}`,
    runsOn: (machine: string) => `Se ejecuta en ${machine}`,
    for: (machine: string) => `Para ${machine}`,
    signed: 'Firmado',
  },

  scope: {
    read: 'Solo lee, no cambia nada',
    review: 'Lee y publica una revisión',
    edit: 'Puede cambiar archivos',
    push: 'Puede cambiar y subir el código',
  },

  detail: {
    runsAloneNote: 'Este handoff se ejecuta solo en un ordenador: se cambia allí.',
    deleted: 'Este handoff se ha eliminado.',
    report: (machine: string) => `Informe de ${machine}`,
    reportEmpty: 'Informe vacío.',
    reply: 'Tu respuesta',
    replies: 'Respuestas',
    actions: 'Acciones del handoff',
  },

  action: {
    done: 'Terminar',
    cancel: 'Cancelar el handoff',
    cancelShort: 'Cancelar',
    restore: 'Restaurar',
    delete: 'Eliminar el handoff',
    deleteShort: 'Eliminar',
    edit: 'Editar',
    reply: 'Responder',
    readReport: 'Leer el informe',
    copyCommand: 'Copiar el comando para retomar',
    copyApproval: 'Copiar el comando',
    get sendToAssistant() {
      return `Enviar a ${assistantName()}`;
    },
    more: 'Más',
  },

  guard: {
    cancelTitle: '¿Cancelar el handoff?',
    cancelMessage: (machine: string) => `Este handoff se ejecuta (o se ejecutará) en ${machine}. Cancelarlo no detiene una ejecución ya iniciada.`,
    cancelAction: 'Cancelar de todos modos',
    cancelKeep: 'Mantener',
    deleteTitle: '¿Eliminar el handoff?',
    deleteMessage: (machine: string) => `Este handoff se ejecuta (o se ejecutará) en ${machine}. Eliminarlo no detiene una ejecución ya iniciada.`,
    deleteAction: 'Eliminar de todos modos',
    deleteKeep: 'Cancelar',
  },

  reply: {
    placeholder: 'Responder…',
    label: (machine: string) => `Respuesta para ${machine}`,
    send: 'Enviar la respuesta',
    footnote: 'Tu respuesta se añade a la nota, pero no relanza la ejecución: aprueba la nota en un ordenador y luego responde desde allí.',
    oneLine: 'La respuesta se envía en una sola línea.',
    add: 'Añadir a la nota',
    addAnyway: 'Añadir algo de todos modos',
  },

  assistant: {
    get needsRepo() {
      return `Este handoff no indica ningún repositorio de GitHub: ${assistantName()} no puede lanzarlo.`;
    },
    jobsOff: 'Los jobs de código están desactivados en el servidor.',
    tooLong: 'Demasiado largo para un job: acorta el objetivo o los próximos pasos.',
  },

  form: {
    title: 'Título',
    repo: 'Repositorio',
    repoPrompt: 'propietario/nombre',
    repoNone: 'Ninguno',
    repoSuggestions: 'Repositorios conocidos',
    branch: 'Rama',
    branchPrompt: 'opcional',
    space: 'Espacio',
    goal: 'Objetivo',
    goalPrompt: 'Lo que hay que conseguir',
    where: 'Estado actual',
    wherePrompt: 'Opcional',
    next: 'Próximos pasos',
    nextPrompt: 'Un paso por línea',
    body: 'Texto',
    monospaced: 'Fuente monoespaciada',
    monospacedShort: 'Monoespaciada',
    create: 'Crear el handoff',
    save: 'Guardar',
    cancel: 'Cancelar',
    footnote: 'Escrito desde la app, sin firmar: nunca se ejecuta solo.',
    counter: (count: string, limit: string) => `${count} / ${limit}`,
    errorTitle: 'Hace falta un título.',
    errorRepo: 'El repositorio se escribe propietario/nombre.',
    errorGoal: 'Hace falta un objetivo.',
    errorNext: 'Hace falta al menos un próximo paso.',
    editTitle: 'Editar el handoff',
    currentVersion: 'Última versión',
    discardTitle: '¿Descartar los cambios?',
    discardConfirm: 'Descartar',
    discardKeep: 'Seguir editando',
  },

  toast: {
    done: 'Handoff terminado',
    canceled: 'Handoff cancelado',
    restored: 'Handoff restaurado',
    deleted: 'Handoff eliminado',
    created: 'Handoff creado',
    saved: 'Handoff guardado',
    replied: 'Respuesta añadida a la nota',
    commandCopied: 'Comando copiado',
    sentToAssistant: (job: string) => `${assistantName()} inicia el job ${job}`,
    alreadySentToAssistant: (job: string) => `${assistantName()} ya tiene el job ${job}`,
    undo: 'Deshacer',
  },
};

const zh: typeof fr = {
  title: '交接',
  new: '新建交接',
  empty: '没有交接。',
  count: (n: number) => `${n} 个交接`,
  iphone: 'iPhone',

  section: {
    forYou: '需要你处理',
    open: '未完成',
    closed: '已完成',
  },
  group: {
    general: '通用',
  },

  dates: {
    today: '今天',
    tomorrow: '明天',
    yesterday: '昨天',
    dayTime: (day: string, time: string) => `${day} ${time}`,
    dateAt: (day: string, time: string) => `${day} ${time}`,
  },

  row: {
    from: (machine: string) => `来自 ${machine}`,
    for: (machine: string) => `给 ${machine}`,
    runsOn: (machine: string) => `在 ${machine} 上自动运行`,
    runsAlone: '自动运行',
    toSign: (machine: string) => `待在 ${machine} 上批准`,
  },

  status: {
    queued: '等待中',
    running: '运行中',
    done: '已完成',
    needsYou: '等你回复',
    failed: '失败',
    scheduled: (when: string) => `计划于 ${when}`,
    closedDone: '已完成',
    canceled: '已取消',
    pickUp: '待接手',
  },

  state: {
    open: '未完成',
    openDetail: '待在电脑上的会话中接手：',
    fromElsewhere: (machine: string) => `待接手，写于 ${machine}`,
    fromElsewhereDetail: '在电脑上的会话中接手：',
    running: (machine: string) => `正在 ${machine} 上运行`,
    since: (when: string) => `开始于 ${when}`,
    needsYou: (machine: string) => `在 ${machine} 上等你回复`,
    needsYouDetail: '运行因一个问题而停下。在下方回复：你的回复会添加到笔记中。',
    failed: (machine: string) => `在 ${machine} 上失败`,
    failedDetail: '阅读报告，然后在下方回复：你的回复会添加到笔记中。',
    approveFirst: (machine: string) => `请先在 ${machine} 上批准`,
    approveWhy: 'Lineup 只运行你在那台电脑上批准过的笔记。',
    approveSteps: (machine: string) => ['阅读下方的笔记。', `在 ${machine} 上运行此命令：`],
    approveThen: '在那台电脑上回复：任务会重新开始。',
    done: (machine: string) => `已在 ${machine} 上完成`,
    ended: (when: string) => `报告提交于 ${when}`,
    queued: (machine: string) => `等待 ${machine}`,
    queuedDetail: '电脑一同步就会开始。',
    scheduled: (machine: string, when: string) => `计划于 ${when} 在 ${machine} 上运行`,
    closedDone: '已完成',
    canceled: '已取消',
    closedAt: (when: string) => `关闭于 ${when}`,
    get sendingToAssistant() {
      return `正在发送给 ${assistantName()}…`;
    },
    sentToAssistant: (job: string) => `已发送给 ${assistantName()} · 作业 ${job}`,
  },

  chip: {
    from: (machine: string) => `来自 ${machine}`,
    written: (when: string) => `写于 ${when}`,
    repo: (repo: string) => `仓库 ${repo}`,
    branch: (branch: string) => `分支 ${branch}`,
    runsOn: (machine: string) => `在 ${machine} 上运行`,
    for: (machine: string) => `给 ${machine}`,
    signed: '已签名',
  },

  scope: {
    read: '只读取，不做任何改动',
    review: '阅读并发布评审',
    edit: '可以修改文件',
    push: '可以修改并推送代码',
  },

  detail: {
    runsAloneNote: '这个交接在电脑上自动运行：要修改，请到那台电脑上进行。',
    deleted: '这个交接已被删除。',
    report: (machine: string) => `来自 ${machine} 的报告`,
    reportEmpty: '报告为空。',
    reply: '你的回复',
    replies: '回复',
    actions: '交接操作',
  },

  action: {
    done: '结束',
    cancel: '取消交接',
    cancelShort: '取消',
    restore: '恢复',
    delete: '删除交接',
    deleteShort: '删除',
    edit: '编辑',
    reply: '回复',
    readReport: '阅读报告',
    copyCommand: '复制接续命令',
    copyApproval: '复制命令',
    get sendToAssistant() {
      return `发送给 ${assistantName()}`;
    },
    more: '更多',
  },

  guard: {
    cancelTitle: '取消交接？',
    cancelMessage: (machine: string) => `这个交接正在（或将要）在 ${machine} 上运行。取消它不会停止已经开始的运行。`,
    cancelAction: '仍然取消',
    cancelKeep: '保留',
    deleteTitle: '删除交接？',
    deleteMessage: (machine: string) => `这个交接正在（或将要）在 ${machine} 上运行。删除它不会停止已经开始的运行。`,
    deleteAction: '仍然删除',
    deleteKeep: '取消',
  },

  reply: {
    placeholder: '回复…',
    label: (machine: string) => `给 ${machine} 的回复`,
    send: '发送回复',
    footnote: '你的回复会添加到笔记中，但不会重新运行：请先在电脑上批准这条笔记，再从那里回复。',
    oneLine: '回复会以单行发送。',
    add: '添加到笔记',
    addAnyway: '仍要添加一句',
  },

  assistant: {
    get needsRepo() {
      return `这个交接没有指定 GitHub 仓库：${assistantName()} 无法启动它。`;
    },
    jobsOff: '服务器上的代码作业已关闭。',
    tooLong: '对一个作业来说太长了：缩短目标或后续步骤。',
  },

  form: {
    title: '标题',
    repo: '仓库',
    repoPrompt: '所有者/名称',
    repoNone: '无',
    repoSuggestions: '已知仓库',
    branch: '分支',
    branchPrompt: '可选',
    space: '空间',
    goal: '目标',
    goalPrompt: '要达成什么',
    where: '当前进展',
    wherePrompt: '可选',
    next: '后续步骤',
    nextPrompt: '每行一个步骤',
    body: '正文',
    monospaced: '等宽字体',
    monospacedShort: '等宽',
    create: '创建交接',
    save: '保存',
    cancel: '取消',
    footnote: '在 app 中撰写，未签名：它永远不会自动运行。',
    counter: (count: string, limit: string) => `${count} / ${limit}`,
    errorTitle: '需要填写标题。',
    errorRepo: '仓库的格式是“所有者/名称”。',
    errorGoal: '需要填写目标。',
    errorNext: '至少需要一个后续步骤。',
    editTitle: '编辑交接',
    currentVersion: '最新版本',
    discardTitle: '放弃修改？',
    discardConfirm: '放弃',
    discardKeep: '继续编辑',
  },

  toast: {
    done: '交接已结束',
    canceled: '交接已取消',
    restored: '交接已恢复',
    deleted: '交接已删除',
    created: '交接已创建',
    saved: '交接已保存',
    replied: '回复已添加到笔记',
    commandCopied: '命令已复制',
    sentToAssistant: (job: string) => `${assistantName()} 正在启动作业 ${job}`,
    alreadySentToAssistant: (job: string) => `${assistantName()} 已有作业 ${job}`,
    undo: '撤销',
  },
};

export const handoffsCopy = localized({ fr, en, es, zh });
