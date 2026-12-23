/** The words of the assistant's tasks (the native `Tasks` table). */

import { assistantName, assistantPossessive, ofAssistant } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const fr = {
  get title() {
    return `Tâches ${ofAssistant()}`;
  },
  titleIn: (space: string) => `Tâches ${ofAssistant()} ${space}`,
  section: {
    today: 'Aujourd’hui',
    later: 'À venir',
    past: 'Faites',
  },
  count: (n: number) => `${n} ${pluralFr(n, 'tâche', 'tâches')}`,
  action: {
    skip: 'Passer aujourd’hui',
    cancel: 'Annuler la tâche',
    cancelShort: 'Annuler',
    movePro: 'Déplacer vers Pro',
    movePerso: 'Déplacer vers Perso',
  },
  toast: {
    skipped: 'Passée pour aujourd’hui',
    canceled: 'Tâche annulée',
    moved: (space: string) => `Tâche déplacée vers ${space}`,
    undo: 'Annuler',
  },
  empty: 'Aucune tâche prévue.',
  get emptyDetail() {
    return `Demande à ${assistantName()} de s’en charger : la tâche s’écrit ici.`;
  },
  footer: {
    get askAssistant() {
      return `Les tâches s’écrivent en les demandant à ${assistantName()}.`;
    },
    synced: (age: string) => `Synchronisé · ${age}`,
  },
  bannerStale: (age: string) => `Les tâches ne sont plus actualisées. Dernière synchronisation : ${age}.`,
  row: {
    canceled: (when: string) => `annulée ${when}`,
    closed: (when: string) => `terminée ${when}`,
    digest: (n: number) => `digest de ${n}`,
    folded: (digest: string) => `dans « ${digest} »`,
    next: (when: string) => `prochaine : ${when}`,
    overdue: (when: string) => `prévue ${when}`,
    skippedToday: 'passée aujourd’hui',
    until: (day: string) => `jusqu’au ${day}`,
    pending: 'En attente d’envoi',
  },
  unfold: {
    once: (when: string) => `Une seule fois, ${when}`,
    since: (day: string) => `Depuis le ${day}`,
    show: 'Afficher le détail',
  },
};

const en: typeof fr = {
  get title() {
    return `${assistantPossessive()} tasks`;
  },
  titleIn: (space: string) => `${assistantPossessive()} ${space} tasks`,
  section: {
    today: 'Today',
    later: 'Upcoming',
    past: 'Done',
  },
  count: (n: number) => `${n} ${pluralEn(n, 'task', 'tasks')}`,
  action: {
    skip: 'Skip today',
    cancel: 'Cancel task',
    cancelShort: 'Cancel',
    movePro: 'Move to Work',
    movePerso: 'Move to Personal',
  },
  toast: {
    skipped: 'Skipped for today',
    canceled: 'Task cancelled',
    moved: (space: string) => `Task moved to ${space}`,
    undo: 'Undo',
  },
  empty: 'No tasks planned.',
  get emptyDetail() {
    return `Ask ${assistantName()} to take care of it: the task is written here.`;
  },
  footer: {
    get askAssistant() {
      return `Tasks are written by asking ${assistantName()}.`;
    },
    synced: (age: string) => `Synced · ${age}`,
  },
  bannerStale: (age: string) => `Tasks are no longer refreshed. Last sync: ${age}.`,
  row: {
    canceled: (when: string) => `cancelled ${when}`,
    closed: (when: string) => `done ${when}`,
    digest: (n: number) => `digest of ${n}`,
    folded: (digest: string) => `in “${digest}”`,
    next: (when: string) => `next: ${when}`,
    overdue: (when: string) => `planned ${when}`,
    skippedToday: 'skipped today',
    until: (day: string) => `until ${day}`,
    pending: 'Waiting to be sent',
  },
  unfold: {
    once: (when: string) => `Once, ${when}`,
    since: (day: string) => `Since ${day}`,
    show: 'Show details',
  },
};

const es: typeof fr = {
  get title() {
    return `Tareas de ${assistantName()}`;
  },
  titleIn: (space: string) => `Tareas ${space} de ${assistantName()}`,
  section: {
    today: 'Hoy',
    later: 'Próximas',
    past: 'Hechas',
  },
  count: (n: number) => `${n} ${pluralEs(n, 'tarea', 'tareas')}`,
  action: {
    skip: 'Saltar hoy',
    cancel: 'Cancelar tarea',
    cancelShort: 'Cancelar',
    movePro: 'Mover a Trabajo',
    movePerso: 'Mover a Personal',
  },
  toast: {
    skipped: 'Saltada por hoy',
    canceled: 'Tarea cancelada',
    moved: (space: string) => `Tarea movida a ${space}`,
    undo: 'Deshacer',
  },
  empty: 'No hay tareas previstas.',
  get emptyDetail() {
    return `Pídele a ${assistantName()} que se encargue: la tarea se escribe aquí.`;
  },
  footer: {
    get askAssistant() {
      return `Las tareas se escriben pidiéndoselas a ${assistantName()}.`;
    },
    synced: (age: string) => `Sincronizado · ${age}`,
  },
  bannerStale: (age: string) => `Las tareas ya no se actualizan. Última sincronización: ${age}.`,
  row: {
    canceled: (when: string) => `cancelada ${when}`,
    closed: (when: string) => `terminada ${when}`,
    digest: (n: number) => `resumen de ${n}`,
    folded: (digest: string) => `en «${digest}»`,
    next: (when: string) => `próxima: ${when}`,
    overdue: (when: string) => `prevista ${when}`,
    skippedToday: 'saltada hoy',
    until: (day: string) => `hasta el ${day}`,
    pending: 'Pendiente de envío',
  },
  unfold: {
    once: (when: string) => `Una sola vez, ${when}`,
    since: (day: string) => `Desde el ${day}`,
    show: 'Mostrar el detalle',
  },
};

const zh: typeof fr = {
  get title() {
    return `${assistantName()}的任务`;
  },
  titleIn: (space: string) => `${assistantName()}的 ${space} 任务`,
  section: {
    today: '今天',
    later: '即将到来',
    past: '已完成',
  },
  count: (n: number) => `${n} 个任务`,
  action: {
    skip: '今天跳过',
    cancel: '取消任务',
    cancelShort: '取消',
    movePro: '移到“工作”',
    movePerso: '移到“个人”',
  },
  toast: {
    skipped: '今天已跳过',
    canceled: '任务已取消',
    moved: (space: string) => `任务已移到 ${space}`,
    undo: '撤销',
  },
  empty: '没有计划中的任务。',
  get emptyDetail() {
    return `让 ${assistantName()} 来处理：任务会写在这里。`;
  },
  footer: {
    get askAssistant() {
      return `向 ${assistantName()} 提出请求，任务就会写在这里。`;
    },
    synced: (age: string) => `已同步 · ${age}`,
  },
  bannerStale: (age: string) => `任务已不再刷新。上次同步：${age}。`,
  row: {
    canceled: (when: string) => `${when}已取消`,
    closed: (when: string) => `${when}已完成`,
    digest: (n: number) => `${n} 项汇总`,
    folded: (digest: string) => `在“${digest}”中`,
    next: (when: string) => `下次：${when}`,
    overdue: (when: string) => `原定${when}`,
    skippedToday: '今天已跳过',
    until: (day: string) => `截至${day}`,
    pending: '等待发送',
  },
  unfold: {
    once: (when: string) => `仅一次，${when}`,
    since: (day: string) => `自${day}起`,
    show: '显示详情',
  },
};

export const tasksCopy = localized({ fr, en, es, zh });
