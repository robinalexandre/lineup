/** The words of Réglages › Comptes bancaires, in French, English, Spanish and Chinese. */

import { assistantName } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

/** The narrow no-break space before a French colon or question mark. */
const NNBSP = ' ';
/** The no-break space between a number and its unit. */
const NBSP = ' ';

const fr = {
  title: 'Comptes bancaires',
  get linkFooter() {
    return `Les banques ${assistantName()} lit, en lecture seule. Connecte, renouvelle, déconnecte.`;
  },
  get intro() {
    return `Chaque banque connectée avec ton accord, ses comptes et leur dernier solde connu. ${assistantName()} lit seulement${NNBSP}: jamais de virement ni de paiement.`;
  },
  off: 'Le connecteur bancaire n’est pas en place sur ton hub.',
  loading: 'Chargement…',
  empty: 'Aucune banque connectée pour l’instant.',
  emptyHint: `Lier des comptes dans la console Enable Banking a seulement activé l’application${NNBSP}: connecte ta banque ici une fois pour donner à Lineup son propre consentement, valable 90 jours.`,
  connect: 'Connecter une banque',
  connected: (bank: string) => `${bank} connectée`,
  removed: (bank: string) => `${bank} déconnectée`,
  refreshed: (bank: string) => `${bank}${NNBSP}: soldes relus`,
  lastSync: (age: string) => `Dernière synchronisation${NNBSP}: ${age}`,
  neverSynced: 'Pas encore synchronisé',
  status: {
    authorized: 'Consentement actif',
    expired: 'Consentement expiré',
    revoked: 'Consentement révoqué',
    unknown: 'État inconnu',
  },
  validUntil: (date: string) => `Consentement jusqu’au ${date}`,
  expiresIn: (n: number) => `Expire dans ${n}${NBSP}${pluralFr(n, 'jour', 'jours')}`,
  expiresToday: 'Expire aujourd’hui',
  renewHint: 'Renouvelle le consentement pour continuer à lire cette banque.',
  accounts: 'Comptes',
  noAccounts: 'Aucun compte lu pour l’instant.',
  ibanTail: (tail: string) => `•••• ${tail}`,
  noBalance: '—',
  balanceAt: (age: string) => `solde ${age}`,
  renew: 'Renouveler',
  refresh: 'Actualiser',
  refreshing: 'Actualisation…',
  disconnect: 'Déconnecter',
  disconnecting: 'Déconnexion…',
  disconnectTitle: (bank: string) => `Déconnecter « ${bank} »${NNBSP}?`,
  get disconnectMessage() {
    return `${assistantName()} arrête tout de suite de lire cette banque et l’accès est révoqué chez l’agrégateur. Pour la retrouver, il faudra la connecter à nouveau.`;
  },
  actions: (bank: string) => `Actions pour « ${bank} »`,

  alerts: {
    title: 'Alertes',
    get footer() {
      return `Une alerte se crée en demandant à ${assistantName()} dans la discussion, par exemple « préviens-moi si mon compte courant passe sous 500${NBSP}€ ». Elle est vérifiée à chaque synchronisation.`;
    },
    empty: 'Aucune alerte pour l’instant.',
    balanceBelow: (amount: string) => `Solde à ${amount} ou moins`,
    balanceAbove: (amount: string) => `Solde à ${amount} ou plus`,
    incomingTransfer: 'Virement entrant',
    incomingFrom: (match: string) => `Virement entrant de ${match}`,
    atLeast: (amount: string) => `d’au moins ${amount}`,
    expenseAbove: (amount: string) => `Dépense de plus de ${amount}`,
    matching: (match: string) => `contenant « ${match} »`,
    onAccount: (account: string) => `sur ${account}`,
    allAccounts: 'sur tous les comptes',
    muted: 'En sourdine',
    lastFired: (age: string) => `dernière alerte ${age}`,
    remove: 'Supprimer',
    removeTitle: 'Supprimer cette alerte ?',
    removeMessage: (sentence: string) => `« ${sentence} » ne sera plus vérifiée.`,
    actions: (sentence: string) => `Actions pour « ${sentence} »`,
  },

  sheet: {
    title: 'Connecter une banque',
    renewTitle: (bank: string) => `Renouveler « ${bank} »`,
    country: 'Pays',
    bank: 'Banque',
    search: 'Nom de la banque',
    searching: 'Recherche…',
    noBank: 'Aucune banque trouvée pour ces mots.',
    noBankInCountry: 'Aucune banque proposée dans ce pays.',
    beta: 'bêta',
    consentDays: (n: number) => `consentement de ${n}${NBSP}${pluralFr(n, 'jour', 'jours')} au plus`,
    psuType: 'Type de compte',
    personal: 'Particulier',
    business: 'Professionnel',
    footer: 'Tu vas sur la page de ta banque pour donner ton accord, puis tu reviens ici. Lecture seule, jamais de virement ni de paiement. L’accès reste sur ton hub.',
    renewFooter: (n: number) => `Un consentement dure ${n}${NBSP}${pluralFr(n, 'jour', 'jours')} au plus. Le renouveler te renvoie sur la page de ta banque.`,
    back: 'Retour',
    connect: 'Continuer vers la banque',
    connecting: 'Connexion…',
  },

  flow: {
    title: 'Connexion à la banque',
    waiting: 'Ta banque termine la connexion…',
    done: (bank: string) => `${bank} est connectée.`,
    doneAccounts: (n: number) => `${n} ${pluralFr(n, 'compte lu', 'comptes lus')}.`,
    declined: 'Tu as refusé l’accès sur la page de la banque. Rien n’a été connecté.',
    failed: 'La connexion n’a pas abouti. Réessaie.',
    expired: 'La connexion a expiré. Recommence depuis « Connecter une banque ».',
    lost: 'Impossible de lire où en est la connexion.',
    giveUp: 'Abandonner',
    close: 'Fermer',
  },

  error: {
    invalid: 'Le hub a refusé une de ces valeurs.',
    upstream: 'L’agrégateur ne répond pas. Réessaie dans un moment.',
  },
};

const en: typeof fr = {
  title: 'Bank accounts',
  get linkFooter() {
    return `The banks ${assistantName()} reads, read-only. Connect, renew, disconnect.`;
  },
  get intro() {
    return `Every bank connected with your consent, its accounts and their last known balance. ${assistantName()} only reads: never a transfer or a payment.`;
  },
  off: 'The bank connector is not set up on your hub.',
  loading: 'Loading…',
  empty: 'No bank connected yet.',
  emptyHint: 'Linking accounts in the Enable Banking console only activated the application: connect your bank here once to give Lineup its own consent, valid 90 days.',
  connect: 'Connect a bank',
  connected: (bank: string) => `${bank} connected`,
  removed: (bank: string) => `${bank} disconnected`,
  refreshed: (bank: string) => `${bank}: balances read again`,
  lastSync: (age: string) => `Last sync: ${age}`,
  neverSynced: 'Not synced yet',
  status: {
    authorized: 'Consent active',
    expired: 'Consent expired',
    revoked: 'Consent revoked',
    unknown: 'Unknown state',
  },
  validUntil: (date: string) => `Consent until ${date}`,
  expiresIn: (n: number) => `Expires in ${n} ${pluralEn(n, 'day', 'days')}`,
  expiresToday: 'Expires today',
  renewHint: 'Renew the consent to keep reading this bank.',
  accounts: 'Accounts',
  noAccounts: 'No account read yet.',
  ibanTail: (tail: string) => `•••• ${tail}`,
  noBalance: '—',
  balanceAt: (age: string) => `balance ${age}`,
  renew: 'Renew',
  refresh: 'Refresh',
  refreshing: 'Refreshing…',
  disconnect: 'Disconnect',
  disconnecting: 'Disconnecting…',
  disconnectTitle: (bank: string) => `Disconnect “${bank}”?`,
  get disconnectMessage() {
    return `${assistantName()} stops reading this bank at once and the access is revoked at the aggregator. To get it back, connect it again.`;
  },
  actions: (bank: string) => `Actions for “${bank}”`,

  alerts: {
    title: 'Alerts',
    get footer() {
      return `An alert is set by asking ${assistantName()} in the chat, for instance “tell me if my current account goes under €500”. It is checked at each sync.`;
    },
    empty: 'No alert yet.',
    balanceBelow: (amount: string) => `Balance at or under ${amount}`,
    balanceAbove: (amount: string) => `Balance at or over ${amount}`,
    incomingTransfer: 'Incoming transfer',
    incomingFrom: (match: string) => `Incoming transfer from ${match}`,
    atLeast: (amount: string) => `of at least ${amount}`,
    expenseAbove: (amount: string) => `Expense over ${amount}`,
    matching: (match: string) => `matching “${match}”`,
    onAccount: (account: string) => `on ${account}`,
    allAccounts: 'on every account',
    muted: 'Muted',
    lastFired: (age: string) => `last told ${age}`,
    remove: 'Remove',
    removeTitle: 'Remove this alert?',
    removeMessage: (sentence: string) => `“${sentence}” will no longer be checked.`,
    actions: (sentence: string) => `Actions for “${sentence}”`,
  },

  sheet: {
    title: 'Connect a bank',
    renewTitle: (bank: string) => `Renew “${bank}”`,
    country: 'Country',
    bank: 'Bank',
    search: 'Name of the bank',
    searching: 'Searching…',
    noBank: 'No bank found for these words.',
    noBankInCountry: 'No bank offered in this country.',
    beta: 'beta',
    consentDays: (n: number) => `consent of ${n} ${pluralEn(n, 'day', 'days')} at most`,
    psuType: 'Account type',
    personal: 'Personal',
    business: 'Business',
    footer: 'You go to your bank’s page to give your consent, then come back here. Read-only, never a transfer or a payment. The access stays on your hub.',
    renewFooter: (n: number) => `A consent lasts ${n} ${pluralEn(n, 'day', 'days')} at most. Renewing it sends you to your bank’s page again.`,
    back: 'Back',
    connect: 'Continue to the bank',
    connecting: 'Connecting…',
  },

  flow: {
    title: 'Connecting to the bank',
    waiting: 'Your bank is finishing the connection…',
    done: (bank: string) => `${bank} is connected.`,
    doneAccounts: (n: number) => `${n} ${pluralEn(n, 'account', 'accounts')} read.`,
    declined: 'You declined the access on the bank’s page. Nothing was connected.',
    failed: 'The connection did not go through. Try again.',
    expired: 'The connection expired. Start again from “Connect a bank”.',
    lost: 'Cannot read how far the connection is.',
    giveUp: 'Give up',
    close: 'Close',
  },

  error: {
    invalid: 'The hub refused one of these values.',
    upstream: 'The aggregator does not answer. Try again in a moment.',
  },
};

const es: typeof fr = {
  title: 'Cuentas bancarias',
  get linkFooter() {
    return `Los bancos que lee ${assistantName()}, solo lectura. Conecta, renueva, desconecta.`;
  },
  get intro() {
    return `Cada banco conectado con tu consentimiento, sus cuentas y su último saldo conocido. ${assistantName()} solo lee: nunca una transferencia ni un pago.`;
  },
  off: 'El conector bancario no está configurado en tu hub.',
  loading: 'Cargando…',
  empty: 'Ningún banco conectado por ahora.',
  emptyHint: 'Vincular cuentas en la consola de Enable Banking solo activó la aplicación: conecta tu banco aquí una vez para dar a Lineup su propio consentimiento, válido 90 días.',
  connect: 'Conectar un banco',
  connected: (bank: string) => `${bank} conectado`,
  removed: (bank: string) => `${bank} desconectado`,
  refreshed: (bank: string) => `${bank}: saldos leídos de nuevo`,
  lastSync: (age: string) => `Última sincronización: ${age}`,
  neverSynced: 'Aún sin sincronizar',
  status: {
    authorized: 'Consentimiento activo',
    expired: 'Consentimiento caducado',
    revoked: 'Consentimiento revocado',
    unknown: 'Estado desconocido',
  },
  validUntil: (date: string) => `Consentimiento hasta el ${date}`,
  expiresIn: (n: number) => `Caduca en ${n} ${pluralEs(n, 'día', 'días')}`,
  expiresToday: 'Caduca hoy',
  renewHint: 'Renueva el consentimiento para seguir leyendo este banco.',
  accounts: 'Cuentas',
  noAccounts: 'Ninguna cuenta leída por ahora.',
  ibanTail: (tail: string) => `•••• ${tail}`,
  noBalance: '—',
  balanceAt: (age: string) => `saldo ${age}`,
  renew: 'Renovar',
  refresh: 'Actualizar',
  refreshing: 'Actualizando…',
  disconnect: 'Desconectar',
  disconnecting: 'Desconectando…',
  disconnectTitle: (bank: string) => `¿Desconectar «${bank}»?`,
  get disconnectMessage() {
    return `${assistantName()} deja de leer este banco al momento y el acceso se revoca en el agregador. Para recuperarlo, conéctalo de nuevo.`;
  },
  actions: (bank: string) => `Acciones para «${bank}»`,

  alerts: {
    title: 'Alertas',
    get footer() {
      return `Una alerta se crea pidiéndoselo a ${assistantName()} en el chat, por ejemplo «avísame si mi cuenta corriente baja de 500 €». Se comprueba en cada sincronización.`;
    },
    empty: 'Ninguna alerta por ahora.',
    balanceBelow: (amount: string) => `Saldo de ${amount} o menos`,
    balanceAbove: (amount: string) => `Saldo de ${amount} o más`,
    incomingTransfer: 'Transferencia entrante',
    incomingFrom: (match: string) => `Transferencia entrante de ${match}`,
    atLeast: (amount: string) => `de al menos ${amount}`,
    expenseAbove: (amount: string) => `Gasto de más de ${amount}`,
    matching: (match: string) => `que contenga «${match}»`,
    onAccount: (account: string) => `en ${account}`,
    allAccounts: 'en todas las cuentas',
    muted: 'Silenciada',
    lastFired: (age: string) => `último aviso ${age}`,
    remove: 'Eliminar',
    removeTitle: '¿Eliminar esta alerta?',
    removeMessage: (sentence: string) => `«${sentence}» dejará de comprobarse.`,
    actions: (sentence: string) => `Acciones para «${sentence}»`,
  },

  sheet: {
    title: 'Conectar un banco',
    renewTitle: (bank: string) => `Renovar «${bank}»`,
    country: 'País',
    bank: 'Banco',
    search: 'Nombre del banco',
    searching: 'Buscando…',
    noBank: 'Ningún banco encontrado con esas palabras.',
    noBankInCountry: 'Ningún banco disponible en este país.',
    beta: 'beta',
    consentDays: (n: number) => `consentimiento de ${n} ${pluralEs(n, 'día', 'días')} como máximo`,
    psuType: 'Tipo de cuenta',
    personal: 'Particular',
    business: 'Empresa',
    footer: 'Vas a la página de tu banco para dar tu consentimiento y vuelves aquí. Solo lectura, nunca una transferencia ni un pago. El acceso se queda en tu hub.',
    renewFooter: (n: number) => `Un consentimiento dura ${n} ${pluralEs(n, 'día', 'días')} como máximo. Renovarlo te lleva de nuevo a la página de tu banco.`,
    back: 'Atrás',
    connect: 'Continuar al banco',
    connecting: 'Conectando…',
  },

  flow: {
    title: 'Conectando con el banco',
    waiting: 'Tu banco está terminando la conexión…',
    done: (bank: string) => `${bank} está conectado.`,
    doneAccounts: (n: number) => `${n} ${pluralEs(n, 'cuenta leída', 'cuentas leídas')}.`,
    declined: 'Rechazaste el acceso en la página del banco. No se conectó nada.',
    failed: 'La conexión no salió bien. Reintenta.',
    expired: 'La conexión caducó. Vuelve a empezar desde «Conectar un banco».',
    lost: 'No se puede leer en qué punto está la conexión.',
    giveUp: 'Abandonar',
    close: 'Cerrar',
  },

  error: {
    invalid: 'El hub rechazó uno de estos valores.',
    upstream: 'El agregador no responde. Reintenta dentro de un momento.',
  },
};

const zh: typeof fr = {
  title: '银行账户',
  get linkFooter() {
    return `${assistantName()} 以只读方式读取的银行。连接、续期、断开。`;
  },
  get intro() {
    return `经你同意连接的每家银行、其账户和最近已知余额。${assistantName()} 只读取：绝不转账或付款。`;
  },
  off: '你的 hub 未配置银行连接器。',
  loading: '加载中…',
  empty: '还没有连接任何银行。',
  emptyHint: '在 Enable Banking 控制台中关联账户只是激活了应用：在这里连接一次你的银行，给 Lineup 单独授权，有效期 90 天。',
  connect: '连接银行',
  connected: (bank: string) => `${bank} 已连接`,
  removed: (bank: string) => `${bank} 已断开`,
  refreshed: (bank: string) => `${bank}：余额已重新读取`,
  lastSync: (age: string) => `上次同步：${age}`,
  neverSynced: '尚未同步',
  status: {
    authorized: '授权有效',
    expired: '授权已过期',
    revoked: '授权已撤销',
    unknown: '状态未知',
  },
  validUntil: (date: string) => `授权有效至 ${date}`,
  expiresIn: (n: number) => `${n} 天后过期`,
  expiresToday: '今天过期',
  renewHint: '续期授权以继续读取这家银行。',
  accounts: '账户',
  noAccounts: '还没有读取任何账户。',
  ibanTail: (tail: string) => `•••• ${tail}`,
  noBalance: '—',
  balanceAt: (age: string) => `余额更新于${age}`,
  renew: '续期',
  refresh: '刷新',
  refreshing: '正在刷新…',
  disconnect: '断开',
  disconnecting: '正在断开…',
  disconnectTitle: (bank: string) => `断开“${bank}”？`,
  get disconnectMessage() {
    return `${assistantName()} 会立即停止读取这家银行，并在聚合服务处撤销访问权限。要恢复，需要重新连接。`;
  },
  actions: (bank: string) => `“${bank}”的操作`,

  alerts: {
    title: '提醒',
    get footer() {
      return `在聊天中向 ${assistantName()} 提出即可创建提醒，例如“活期账户低于 500 欧元时告诉我”。每次同步时都会检查。`;
    },
    empty: '还没有提醒。',
    balanceBelow: (amount: string) => `余额不高于 ${amount}`,
    balanceAbove: (amount: string) => `余额不低于 ${amount}`,
    incomingTransfer: '转入',
    incomingFrom: (match: string) => `来自 ${match} 的转入`,
    atLeast: (amount: string) => `至少 ${amount}`,
    expenseAbove: (amount: string) => `支出超过 ${amount}`,
    matching: (match: string) => `包含“${match}”`,
    onAccount: (account: string) => `（${account}）`,
    allAccounts: '（所有账户）',
    muted: '已静音',
    lastFired: (age: string) => `上次提醒${age}`,
    remove: '删除',
    removeTitle: '删除此提醒？',
    removeMessage: (sentence: string) => `“${sentence}”将不再被检查。`,
    actions: (sentence: string) => `“${sentence}”的操作`,
  },

  sheet: {
    title: '连接银行',
    renewTitle: (bank: string) => `续期“${bank}”`,
    country: '国家或地区',
    bank: '银行',
    search: '银行名称',
    searching: '正在搜索…',
    noBank: '没有找到匹配这些词的银行。',
    noBankInCountry: '该国家或地区暂无可用银行。',
    beta: '测试版',
    consentDays: (n: number) => `授权最长 ${n} 天`,
    psuType: '账户类型',
    personal: '个人',
    business: '企业',
    footer: '你会前往银行页面给予同意，然后回到这里。只读，绝不转账或付款。访问权限保存在你的 hub 上。',
    renewFooter: (n: number) => `一次授权最长 ${n} 天。续期会再次带你前往银行页面。`,
    back: '返回',
    connect: '前往银行',
    connecting: '正在连接…',
  },

  flow: {
    title: '正在连接银行',
    waiting: '你的银行正在完成连接…',
    done: (bank: string) => `${bank} 已连接。`,
    doneAccounts: (n: number) => `已读取 ${n} 个账户。`,
    declined: '你在银行页面上拒绝了访问。没有连接任何内容。',
    failed: '连接未成功。请重试。',
    expired: '连接已过期。请从“连接银行”重新开始。',
    lost: '无法读取连接的进度。',
    giveUp: '放弃',
    close: '关闭',
  },

  error: {
    invalid: 'hub 拒绝了其中一个值。',
    upstream: '聚合服务没有响应。请稍后重试。',
  },
};

export const bankingCopy = localized({ fr, en, es, zh });
