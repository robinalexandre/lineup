/**
 * The words of a PR's files viewed, merge queue, stack and threads resolved after a push
 * (docs/hub-api.md §7.4), as the native PR screens.
 */

import { localized } from '../../shared/i18n';

const fr = {
  viewed: {
    label: 'Vu',
    labelFor: (path: string) => `Marquer ${path} comme vu sur GitHub`,
    footnote: 'Les fichiers vus sont ceux de GitHub\u202f: ils se synchronisent avec ta page GitHub.',
  },
  queue: {
    add: 'Ajouter à la file de fusion',
    remove: 'Retirer de la file de fusion',
    confirmAdd: (ref: string, base: string, head: string) =>
      `Ajouter ${ref} à la file de fusion de ${base}\u202f? Le commit ${head} sera testé puis fusionné par GitHub.`,
    confirmRemove: (ref: string) => `Retirer ${ref} de la file de fusion\u202f?`,
    added: (ref: string) => `${ref} ajoutée à la file de fusion`,
    removed: (ref: string) => `${ref} retirée de la file de fusion`,
    is: (position: number | null) => (position ? `Dans la file de fusion, position ${position}` : 'Dans la file de fusion'),
  },
  stack: {
    title: 'Pile de PR',
    here: 'cette PR',
    onTop: 'Ouvrir une PR au-dessus',
    baseGone: 'La PR de base est déjà fusionnée ou fermée\u202f: change la base de cette PR sur GitHub.',
    forks: 'Plusieurs PR reposent sur la même branche.',
    cycle: 'Les branches de ces PR se bouclent\u202f: la pile est coupée.',
    truncated: 'La pile est plus longue que ce qui est affiché.',
    state: { open: 'ouverte', merged: 'fusionnée', closed: 'fermée' } as Record<string, string>,
    draft: 'brouillon',
    sheetTitle: 'Ouvrir une PR au-dessus',
    branch: 'Branche de la nouvelle PR (dans ce dépôt)',
    fieldTitle: 'Titre',
    fieldDescription: 'Description',
    asDraft: 'En brouillon',
    open: 'Ouvrir la PR',
    footnote: (base: string, head: string) =>
      `Créée sur GitHub à ton nom, avec ${base} pour base, au commit ${head}\u202f; refusée si un push arrive entre-temps.`,
    opened: (number: number) => `PR #${number} ouverte`,
  },
  threads: {
    afterPush: 'Résoudre après le prochain push',
    afterPushOn: 'Sera résolu après le prochain push',
    label: (place: string) => `Résoudre le fil ${place} sur GitHub après le prochain push`,
    footnote:
      'Résolus une seule fois, sur GitHub, quand un nouveau commit arrive après ton choix\u202f; un fil auquel quelqu’un répond entre-temps reste ouvert.',
    saved: 'Fil suivi',
    cleared: 'Fil laissé ouvert',
  },
};

const en: typeof fr = {
  viewed: {
    label: 'Viewed',
    labelFor: (path) => `Mark ${path} as viewed on GitHub`,
    footnote: 'Viewed files are GitHub’s: they sync with your GitHub page.',
  },
  queue: {
    add: 'Add to the merge queue',
    remove: 'Remove from the merge queue',
    confirmAdd: (ref, base, head) => `Add ${ref} to the merge queue of ${base}? GitHub will test commit ${head}, then merge it.`,
    confirmRemove: (ref) => `Remove ${ref} from the merge queue?`,
    added: (ref) => `${ref} added to the merge queue`,
    removed: (ref) => `${ref} removed from the merge queue`,
    is: (position) => (position ? `In the merge queue, position ${position}` : 'In the merge queue'),
  },
  stack: {
    title: 'PR stack',
    here: 'this PR',
    onTop: 'Open a PR on top',
    baseGone: 'The base PR is already merged or closed: change this PR’s base on GitHub.',
    forks: 'Several PRs are based on the same branch.',
    cycle: 'These PRs’ branches loop: the stack is cut.',
    truncated: 'The stack is longer than what is shown.',
    state: { open: 'open', merged: 'merged', closed: 'closed' },
    draft: 'draft',
    sheetTitle: 'Open a PR on top',
    branch: 'Branch of the new PR (in this repository)',
    fieldTitle: 'Title',
    fieldDescription: 'Description',
    asDraft: 'As a draft',
    open: 'Open the PR',
    footnote: (base, head) => `Created on GitHub as you, based on ${base}, at commit ${head}; refused if a push comes in between.`,
    opened: (number) => `PR #${number} opened`,
  },
  threads: {
    afterPush: 'Resolve after the next push',
    afterPushOn: 'Will be resolved after the next push',
    label: (place) => `Resolve the thread ${place} on GitHub after the next push`,
    footnote: 'Resolved once, on GitHub, when a new commit follows your choice; a thread someone answers meanwhile stays open.',
    saved: 'Thread followed',
    cleared: 'Thread left open',
  },
};

const es: typeof fr = {
  viewed: {
    label: 'Visto',
    labelFor: (path) => `Marcar ${path} como visto en GitHub`,
    footnote: 'Los archivos vistos son los de GitHub: se sincronizan con tu página de GitHub.',
  },
  queue: {
    add: 'Añadir a la cola de fusión',
    remove: 'Quitar de la cola de fusión',
    confirmAdd: (ref, base, head) => `¿Añadir ${ref} a la cola de fusión de ${base}? GitHub probará el commit ${head} y lo fusionará.`,
    confirmRemove: (ref) => `¿Quitar ${ref} de la cola de fusión?`,
    added: (ref) => `${ref} añadida a la cola de fusión`,
    removed: (ref) => `${ref} quitada de la cola de fusión`,
    is: (position) => (position ? `En la cola de fusión, posición ${position}` : 'En la cola de fusión'),
  },
  stack: {
    title: 'Pila de PR',
    here: 'esta PR',
    onTop: 'Abrir una PR encima',
    baseGone: 'La PR base ya está fusionada o cerrada: cambia la base de esta PR en GitHub.',
    forks: 'Varias PR se apoyan en la misma rama.',
    cycle: 'Las ramas de estas PR forman un bucle: la pila se corta.',
    truncated: 'La pila es más larga de lo que se muestra.',
    state: { open: 'abierta', merged: 'fusionada', closed: 'cerrada' },
    draft: 'borrador',
    sheetTitle: 'Abrir una PR encima',
    branch: 'Rama de la nueva PR (en este repositorio)',
    fieldTitle: 'Título',
    fieldDescription: 'Descripción',
    asDraft: 'Como borrador',
    open: 'Abrir la PR',
    footnote: (base, head) => `Creada en GitHub a tu nombre, con ${base} como base, en el commit ${head}; se rechaza si llega un push entre tanto.`,
    opened: (number) => `PR #${number} abierta`,
  },
  threads: {
    afterPush: 'Resolver tras el próximo push',
    afterPushOn: 'Se resolverá tras el próximo push',
    label: (place) => `Resolver el hilo ${place} en GitHub tras el próximo push`,
    footnote: 'Se resuelven una sola vez, en GitHub, cuando llega un commit nuevo tras tu elección; un hilo al que alguien responde entre tanto sigue abierto.',
    saved: 'Hilo seguido',
    cleared: 'Hilo dejado abierto',
  },
};

const zh: typeof fr = {
  viewed: {
    label: '已查看',
    labelFor: (path) => `在 GitHub 上将 ${path} 标记为已查看`,
    footnote: '已查看的文件以 GitHub 为准：会与你的 GitHub 页面同步。',
  },
  queue: {
    add: '加入合并队列',
    remove: '移出合并队列',
    confirmAdd: (ref, base, head) => `将 ${ref} 加入 ${base} 的合并队列？GitHub 会测试提交 ${head} 后再合并。`,
    confirmRemove: (ref) => `将 ${ref} 移出合并队列？`,
    added: (ref) => `${ref} 已加入合并队列`,
    removed: (ref) => `${ref} 已移出合并队列`,
    is: (position) => (position ? `在合并队列中，第 ${position} 位` : '在合并队列中'),
  },
  stack: {
    title: 'PR 堆叠',
    here: '这个 PR',
    onTop: '在其上打开新的 PR',
    baseGone: '基础 PR 已合并或关闭：请在 GitHub 上更改此 PR 的基础分支。',
    forks: '有多个 PR 基于同一分支。',
    cycle: '这些 PR 的分支形成了环：堆叠已截断。',
    truncated: '堆叠比显示的更长。',
    state: { open: '打开', merged: '已合并', closed: '已关闭' },
    draft: '草稿',
    sheetTitle: '在其上打开新的 PR',
    branch: '新 PR 的分支（在此仓库中）',
    fieldTitle: '标题',
    fieldDescription: '描述',
    asDraft: '作为草稿',
    open: '打开 PR',
    footnote: (base, head) => `以你的名义在 GitHub 上创建，基础分支为 ${base}，针对提交 ${head}；其间若有新推送则会被拒绝。`,
    opened: (number) => `已打开 PR #${number}`,
  },
  threads: {
    afterPush: '下次推送后解决',
    afterPushOn: '将在下次推送后解决',
    label: (place) => `下次推送后在 GitHub 上解决讨论 ${place}`,
    footnote: '只会在 GitHub 上解决一次，即你选择之后出现新提交时；其间有人回复的讨论会保持打开。',
    saved: '已跟踪该讨论',
    cleared: '该讨论保持打开',
  },
};

export const prExtrasCopy = localized({ fr, en, es, zh });
