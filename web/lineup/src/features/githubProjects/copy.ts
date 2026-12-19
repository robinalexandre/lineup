/** The words of GitHub Projects (docs/hub-api.md §38): a board by Status, a table, cards moved. */

import { localized } from '../../shared/i18n';

const fr = {
  title: 'Projets GitHub',
  subtitle: 'Les projets GitHub de ton compte et de tes organisations, en tableau par statut ou en table.',
  linkFooter: 'Tableaux et tables',
  loading: 'Chargement…',
  off: 'Les projets GitHub ne sont pas disponibles sur ce serveur.',
  list: {
    empty: 'Aucun projet GitHub accessible avec ce jeton.',
    closed: 'Fermé',
    more: 'D’autres projets existent, non affichés.',
    open: (title: string) => `Ouvrir ${title}`,
  },
  project: {
    back: 'Projets GitHub',
    views: 'Affichage',
    board: 'Tableau',
    table: 'Table',
    noBoard: 'Ce projet n’a pas de champ Statut à choix unique\u202F: il s’affiche en table seulement.',
    groupBy: 'Regrouper par',
    noStatus: 'Sans statut',
    count: (n: number) => (n === 1 ? '1 carte' : `${n} cartes`),
    truncated: (n: number) => `Seules les ${n} premières cartes sont affichées.`,
    empty: 'Aucune carte.',
    moveTo: (title: string) => `Déplacer ${title}`,
    moveHint: 'Déplacer vers…',
    moved: (status: string) => `Déplacée vers ${status}`,
    changed: 'La carte a changé sur GitHub depuis son affichage\u202F: rien n’a été déplacé. Elle est à jour.',
    actionsOff: 'Déplacer des cartes est désactivé sur ce serveur (HUB_GITHUB_ACTIONS).',
    open: (title: string) => `Ouvrir ${title} sur GitHub`,
    columns: { title: 'Titre', status: 'Statut' },
    kinds: { issue: 'Issue', pull_request: 'Pull request', draft: 'Brouillon' } as Record<string, string>,
  },
  errors: {
    scope:
      'Le jeton GitHub ne peut pas utiliser les Projects. Il lui faut le droit read:project pour voir un tableau et project pour déplacer des cartes. Ajoute-le au jeton sur github.com/settings/tokens.',
    token: 'GitHub n’a pas accepté le jeton.',
    upstream: 'GitHub ne répond pas. Réessaie.',
    notFound: 'Ce projet n’existe plus ou n’est plus accessible.',
  },
};

const en: typeof fr = {
  title: 'GitHub Projects',
  subtitle: 'The GitHub projects of your account and organizations, as a board by status or a table.',
  linkFooter: 'Boards and tables',
  loading: 'Loading…',
  off: 'GitHub Projects are not available on this server.',
  list: {
    empty: 'No GitHub project is reachable with this token.',
    closed: 'Closed',
    more: 'More projects exist, not shown.',
    open: (title) => `Open ${title}`,
  },
  project: {
    back: 'GitHub Projects',
    views: 'View',
    board: 'Board',
    table: 'Table',
    noBoard: 'This project has no single-select Status field: it is shown as a table only.',
    groupBy: 'Group by',
    noStatus: 'No status',
    count: (n) => (n === 1 ? '1 card' : `${n} cards`),
    truncated: (n) => `Only the first ${n} cards are shown.`,
    empty: 'No cards.',
    moveTo: (title) => `Move ${title}`,
    moveHint: 'Move to…',
    moved: (status) => `Moved to ${status}`,
    changed: 'The card changed on GitHub since it was shown: nothing was moved. It is up to date now.',
    actionsOff: 'Moving cards is turned off on this server (HUB_GITHUB_ACTIONS).',
    open: (title) => `Open ${title} on GitHub`,
    columns: { title: 'Title', status: 'Status' },
    kinds: { issue: 'Issue', pull_request: 'Pull request', draft: 'Draft' },
  },
  errors: {
    scope:
      'The GitHub token cannot use Projects. It needs the read:project scope to look at a board and project to move cards. Add it to the token at github.com/settings/tokens.',
    token: 'GitHub did not accept the token.',
    upstream: 'GitHub is not answering. Try again.',
    notFound: 'This project no longer exists or is no longer reachable.',
  },
};

const es: typeof fr = {
  title: 'Proyectos de GitHub',
  subtitle: 'Los proyectos de GitHub de tu cuenta y tus organizaciones, como tablero por estado o como tabla.',
  linkFooter: 'Tableros y tablas',
  loading: 'Cargando…',
  off: 'Los proyectos de GitHub no están disponibles en este servidor.',
  list: {
    empty: 'Ningún proyecto de GitHub es accesible con este token.',
    closed: 'Cerrado',
    more: 'Hay más proyectos, no se muestran.',
    open: (title) => `Abrir ${title}`,
  },
  project: {
    back: 'Proyectos de GitHub',
    views: 'Vista',
    board: 'Tablero',
    table: 'Tabla',
    noBoard: 'Este proyecto no tiene un campo Estado de selección única: se muestra solo como tabla.',
    groupBy: 'Agrupar por',
    noStatus: 'Sin estado',
    count: (n) => (n === 1 ? '1 tarjeta' : `${n} tarjetas`),
    truncated: (n) => `Solo se muestran las primeras ${n} tarjetas.`,
    empty: 'No hay tarjetas.',
    moveTo: (title) => `Mover ${title}`,
    moveHint: 'Mover a…',
    moved: (status) => `Movida a ${status}`,
    changed: 'La tarjeta cambió en GitHub desde que se mostró: no se movió nada. Ya está al día.',
    actionsOff: 'Mover tarjetas está desactivado en este servidor (HUB_GITHUB_ACTIONS).',
    open: (title) => `Abrir ${title} en GitHub`,
    columns: { title: 'Título', status: 'Estado' },
    kinds: { issue: 'Incidencia', pull_request: 'Pull request', draft: 'Borrador' },
  },
  errors: {
    scope:
      'El token de GitHub no puede usar Projects. Necesita el permiso read:project para ver un tablero y project para mover tarjetas. Añádelo al token en github.com/settings/tokens.',
    token: 'GitHub no aceptó el token.',
    upstream: 'GitHub no responde. Inténtalo de nuevo.',
    notFound: 'Este proyecto ya no existe o ya no es accesible.',
  },
};

const zh: typeof fr = {
  title: 'GitHub 项目',
  subtitle: '你的账户和组织的 GitHub 项目，可按状态显示为看板或表格。',
  linkFooter: '看板和表格',
  loading: '加载中…',
  off: '此服务器不提供 GitHub 项目。',
  list: {
    empty: '此令牌无法访问任何 GitHub 项目。',
    closed: '已关闭',
    more: '还有更多项目，未显示。',
    open: (title) => `打开 ${title}`,
  },
  project: {
    back: 'GitHub 项目',
    views: '视图',
    board: '看板',
    table: '表格',
    noBoard: '此项目没有单选的“状态”字段：只显示为表格。',
    groupBy: '分组依据',
    noStatus: '无状态',
    count: (n) => `${n} 张卡片`,
    truncated: (n) => `只显示前 ${n} 张卡片。`,
    empty: '没有卡片。',
    moveTo: (title) => `移动 ${title}`,
    moveHint: '移动到…',
    moved: (status) => `已移动到 ${status}`,
    changed: '自显示以来，卡片已在 GitHub 上变化：没有移动任何内容。现已更新。',
    actionsOff: '此服务器已关闭移动卡片（HUB_GITHUB_ACTIONS）。',
    open: (title) => `在 GitHub 上打开 ${title}`,
    columns: { title: '标题', status: '状态' },
    kinds: { issue: '问题', pull_request: '拉取请求', draft: '草稿' },
  },
  errors: {
    scope:
      'GitHub 令牌无法使用项目。查看看板需要 read:project 权限，移动卡片需要 project 权限。请在 github.com/settings/tokens 为令牌添加。',
    token: 'GitHub 不接受此令牌。',
    upstream: 'GitHub 没有响应，请重试。',
    notFound: '此项目已不存在或无法再访问。',
  },
};

export const githubProjectsCopy = localized({ fr, en, es, zh });
