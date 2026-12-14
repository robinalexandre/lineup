/**
 * The words of the "Related" section of a PR, a run and an issue (docs/hub-api.md §7.1), as the
 * native `DevRelatedSection`.
 */

import { localized } from '../../shared/i18n';

const fr = {
  title: 'Éléments liés',
  pr: (n: number | null) => (n ? `PR #${n}` : 'PR'),
  issue: (n: number | null) => (n ? `Issue #${n}` : 'Issue'),
  workItem: (n: number | null) => (n ? `Élément de travail #${n}` : 'Élément de travail'),
  run: (name: string, n: number | null) => (n ? `${name} #${n}` : name),
  deployment: 'Déploiement en attente de revue',
  branch: (name: string) => `Branche ${name}`,
  state: { open: 'ouverte', merged: 'fusionnée', closed: 'fermée', waiting: 'en attente' } as Record<string, string>,
  closedByThis: 'fermée par cette PR',
  mentioned: 'mentionnée',
  closesIt: 'la ferme',
  mentionsIt: 'la mentionne',
  openOn: (what: string, host: string) => `Ouvrir ${what} sur ${host}`,
};

const en: typeof fr = {
  title: 'Related',
  pr: (n) => (n ? `PR #${n}` : 'PR'),
  issue: (n) => (n ? `Issue #${n}` : 'Issue'),
  workItem: (n) => (n ? `Work item #${n}` : 'Work item'),
  run: (name, n) => (n ? `${name} #${n}` : name),
  deployment: 'Deployment waiting for review',
  branch: (name) => `Branch ${name}`,
  state: { open: 'open', merged: 'merged', closed: 'closed', waiting: 'waiting' },
  closedByThis: 'closed by this PR',
  mentioned: 'mentioned',
  closesIt: 'closes it',
  mentionsIt: 'mentions it',
  openOn: (what, host) => `Open ${what} on ${host}`,
};

const es: typeof fr = {
  title: 'Relacionados',
  pr: (n) => (n ? `PR #${n}` : 'PR'),
  issue: (n) => (n ? `Issue #${n}` : 'Issue'),
  workItem: (n) => (n ? `Elemento de trabajo #${n}` : 'Elemento de trabajo'),
  run: (name, n) => (n ? `${name} #${n}` : name),
  deployment: 'Despliegue pendiente de revisión',
  branch: (name) => `Rama ${name}`,
  state: { open: 'abierta', merged: 'fusionada', closed: 'cerrada', waiting: 'pendiente' },
  closedByThis: 'cerrada por esta PR',
  mentioned: 'mencionada',
  closesIt: 'la cierra',
  mentionsIt: 'la menciona',
  openOn: (what, host) => `Abrir ${what} en ${host}`,
};

const zh: typeof fr = {
  title: '相关项',
  pr: (n) => (n ? `PR #${n}` : 'PR'),
  issue: (n) => (n ? `Issue #${n}` : 'Issue'),
  workItem: (n) => (n ? `工作项 #${n}` : '工作项'),
  run: (name, n) => (n ? `${name} #${n}` : name),
  deployment: '等待审核的部署',
  branch: (name) => `分支 ${name}`,
  state: { open: '打开', merged: '已合并', closed: '已关闭', waiting: '等待中' },
  closedByThis: '由此 PR 关闭',
  mentioned: '被提及',
  closesIt: '关闭此 issue',
  mentionsIt: '提及此 issue',
  openOn: (what, host) => `在 ${host} 上打开 ${what}`,
};

export const relatedCopy = localized({ fr, en, es, zh });
