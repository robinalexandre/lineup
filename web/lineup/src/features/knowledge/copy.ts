/**
 * The words of Savoir (the knowledge map), from the native app's `Knowledge.xcstrings`
 * (DESIGN §7.12). ` ` is the narrow no-break space of French typography, ` ` the
 * no-break space between a number and its word.
 */

import { assistantName } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const count = (n: number, one: string, other: string) => `${n} ${pluralFr(n,one, other)}`;

const countEn = (n: number, one: string, other: string) => `${n} ${pluralEn(n, one, other)}`;

const countEs = (n: number, one: string, other: string) => `${n} ${pluralEs(n, one, other)}`;

const fr = {
  title: 'Savoir',

  count: {
    notes: (n: number) => count(n, 'fiche', 'fiches'),
    groups: (n: number) => count(n, 'groupe', 'groupes'),
    links: (n: number) => count(n, 'lien', 'liens'),
    similar: (n: number) => count(n, 'proche', 'proches'),
  },
  /** "262 fiches · 11 groupes". */
  summary: (notes: number, groups: number) =>
    `${fr.count.notes(notes)} · ${fr.count.groups(groups)}`,

  type: {
    project: 'Projet',
    feedback: 'Retour',
    fact: 'Fait',
    reference: 'Référence',
    decision: 'Décision',
    howto: 'Mode d’emploi',
    event: 'Événement',
    person: 'Personne',
    user: 'Profil',
    other: 'Autres',
    unknown: 'Fiche',
  },

  root: {
    get assistant() {
      return assistantName();
    },
    knowledge: 'Connaissances',
    memory: 'Mémoire globale',
    'memory-repos': 'Dépôts',
    'memory-folders': 'Dossiers',
    unknown: 'Autres',
  },

  view: {
    label: 'Présentation',
    map: 'Carte',
    list: 'Liste',
  },

  color: {
    label: 'Couleur',
    group: 'Groupe',
    type: 'Type',
    space: 'Espace',
    age: 'Âge',
    ungrouped: 'Sans groupe',
    otherGroups: 'Autres groupes',
    age30: 'Moins d’un mois',
    age180: 'Moins de six mois',
    age365: 'Moins d’un an',
    ageOlder: 'Plus d’un an',
    ageUnknown: 'Sans date',
  },

  linksMode: {
    label: 'Liens affichés',
    links: 'Liens',
    linksSimilar: 'Liens et proches',
  },

  map: {
    label: (notes: string, groups: string) => `Carte, ${notes}, ${groups}.`,
    selected: (title: string) => `Fiche sélectionnée : ${title}.`,
    hint: 'Glisse pour tourner, molette ou pincement pour zoomer, Alt + glisser pour déplacer. Flèches pour tourner, Maj + flèches pour déplacer, + et − pour zoomer.',
    overview: 'Vue d’ensemble',
    zoomIn: 'Zoom avant',
    zoomOut: 'Zoom arrière',
    fullScreen: 'Plein écran',
    fullScreenExit: 'Quitter le plein écran',
    switchToList: 'Passer à la liste',
  },

  groups: {
    title: 'Groupes',
    mode: 'Regrouper',
    byTopic: 'Par sujet',
    bySource: 'Par source',
    empty: 'Aucun groupe pour l’instant.',
    hint: 'Montre ce groupe sur la carte',
    sourceHint: 'Garde seulement cette source sur la carte',
    sourceHintSelected: 'Remet toutes les sources sur la carte',
    subgroupHint: 'Montre ce groupe dans cette source sur la carte',
    showAll: (n: number) => `Tout voir (${n})`,
    showLess: 'Voir moins',
    groupA11y: (label: string, n: number) => `${label.replace(/ · /g, ', ')}, ${fr.count.notes(n)}`,
    /** "Dépôts, widgets, 41 fiches, 3 groupes". */
    sourceA11y: (name: string, n: number, groups: number) =>
      `${name.replace(/ › /g, ', ')}, ${fr.count.notes(n)}, ${fr.count.groups(groups)}`,
  },

  filter: {
    title: 'Filtres',
    active: (n: number) => `Filtres, ${n} ${pluralFr(n,'actif', 'actifs')}`,
    space: 'Espace',
    type: 'Type',
    folder: 'Dossier',
    topics: 'Sujets',
    media: 'Seulement avec image ou vidéo',
    expired: 'Afficher les fiches expirées',
    reset: 'Réinitialiser',
  },

  sort: {
    label: 'Trier',
    byGroup: 'Par groupe',
    byFolder: 'Par dossier',
    byType: 'Par type',
    mostLinked: 'Les plus liées',
    newest: 'Les plus récentes',
  },

  section: {
    all: 'Toutes les fiches',
    ungrouped: 'Sans groupe',
  },

  search: {
    prompt: 'Filtrer les fiches',
    label: 'Rechercher dans Savoir',
    titles: 'Fiches',
    inText: 'Dans le texte',
    none: (query: string) => `Rien pour « ${query} ».`,
    includeExpired: 'Chercher aussi dans les fiches expirées',
    offline: 'Recherche dans le texte indisponible hors ligne.',
    failed: 'Recherche dans le texte indisponible pour l’instant.',
    showOnMap: 'Voir sur la carte',
    clear: 'Effacer la recherche',
  },

  fiche: {
    close: 'Fermer la fiche',
    back: 'Fiche précédente',
    forward: 'Fiche suivante',
    created: (day: string) => `Créée le ${day}`,
    validUntil: (day: string) => `Valable jusqu’au ${day}`,
    expiredSince: (day: string) => `Expirée depuis le ${day}`,
    trust: {
      user: 'Écrite par toi',
      agent: 'Écrite par un agent',
      'third-party': 'Source externe',
    },
    source: {
      session: 'session',
      pr: (ref: string) => `PR ${ref}`,
      curator: 'curation',
      mail: 'mail',
      web: 'web',
    },
    links: (n: number) => `Liens (${n})`,
    similar: (n: number) => `Proches (${n})`,
    sameTopic: 'Même sujet',
    missing: (n: number) => `${n} ${pluralFr(n,'fiche citée manquante', 'fiches citées manquantes')}`,
    missingLink: 'Fiche manquante',
    filterHint: 'Filtre la carte',
    externalLinks: 'Contenu externe : les liens sont désactivés.',
    truncated: 'La fin de cette fiche est trop longue pour l’app.',
    unavailable: 'Le texte de cette fiche n’est pas disponible pour l’instant.',
    notOpened: 'Cette fiche n’a pas encore été ouverte sur cet appareil.',
    loading: 'Chargement de la fiche',
  },

  media: {
    title: 'Images et vidéos',
    close: 'Fermer',
    zoomIn: 'Agrandir',
    zoomOut: 'Réduire',
    open: (name: string) => `Ouvrir l’image ${name}`,
    play: (name: string) => `Lire la vidéo ${name}`,
    loading: 'Chargement…',
    save: 'Enregistrer la vidéo',
    imageFailed: (name: string) => `L’image ${name} n’est pas disponible pour l’instant.`,
    videoFailed: (name: string) => `La vidéo ${name} n’est pas disponible pour l’instant.`,
    videoUnreadable: (name: string) => `Ce navigateur ne sait pas lire ${name}.`,
    withImage: 'avec image',
    withVideo: 'avec vidéo',
    withBoth: 'avec image et vidéo',
  },

  relation: {
    cites: 'cite',
    citedBy: 'citée par',
    both: 'liens dans les deux sens',
  },

  closeness: {
    veryClose: 'Très proche',
    close: 'Proche',
    near: 'Voisine',
  },

  action: {
    center: 'Centrer sur la carte',
    neighbours: 'Voir ses proches',
    copyName: 'Copier le nom',
    copyLink: 'Copier le lien',
    copyCommand: 'Copier la commande',
  },

  copied: {
    name: 'Nom copié',
    link: 'Lien copié',
    command: 'Commande copiée',
  },

  row: {
    created: (day: string) => `créée le ${day}`,
    expired: 'expirée',
  },

  state: {
    preparing: 'Préparation de la carte…',
    building: 'La carte se calcule. Les fiches sont déjà dans la liste.',
    disabled: 'La base de connaissances n’est pas activée sur le serveur.',
    empty: 'Aucune fiche pour l’instant.',
    gone: 'Introuvable : cette fiche a été renommée ou supprimée.',
    noMatch: 'Aucune fiche ne correspond.',
    resetFilters: 'Réinitialiser les filtres',
    unavailable: 'Savoir indisponible',
    updated: (n: number) =>
      n > 0
        ? `Carte mise à jour · ${n} ${pluralFr(n,'nouvelle fiche', 'nouvelles fiches')}`
        : 'Carte mise à jour',
  },
};

const en: typeof fr = {
  title: 'Knowledge',

  count: {
    notes: (n: number) => countEn(n, 'note', 'notes'),
    groups: (n: number) => countEn(n, 'group', 'groups'),
    links: (n: number) => countEn(n, 'link', 'links'),
    similar: (n: number) => countEn(n, 'similar', 'similar'),
  },
  summary: (notes: number, groups: number) => `${en.count.notes(notes)} · ${en.count.groups(groups)}`,

  type: {
    project: 'Project',
    feedback: 'Feedback',
    fact: 'Fact',
    reference: 'Reference',
    decision: 'Decision',
    howto: 'How-to',
    event: 'Event',
    person: 'Person',
    user: 'Profile',
    other: 'Other',
    unknown: 'Note',
  },

  root: {
    get assistant() {
      return assistantName();
    },
    knowledge: 'Knowledge',
    memory: 'Global memory',
    'memory-repos': 'Repos',
    'memory-folders': 'Folders',
    unknown: 'Other',
  },

  view: {
    label: 'Layout',
    map: 'Map',
    list: 'List',
  },

  color: {
    label: 'Colour',
    group: 'Group',
    type: 'Type',
    space: 'Space',
    age: 'Age',
    ungrouped: 'No group',
    otherGroups: 'Other groups',
    age30: 'Less than a month',
    age180: 'Less than six months',
    age365: 'Less than a year',
    ageOlder: 'Over a year',
    ageUnknown: 'No date',
  },

  linksMode: {
    label: 'Links shown',
    links: 'Links',
    linksSimilar: 'Links and similar',
  },

  map: {
    label: (notes: string, groups: string) => `Map, ${notes}, ${groups}.`,
    selected: (title: string) => `Selected note: ${title}.`,
    hint: 'Drag to turn, wheel or pinch to zoom, Alt + drag to move. Arrows to turn, Shift + arrows to move, + and − to zoom.',
    overview: 'Overview',
    zoomIn: 'Zoom in',
    zoomOut: 'Zoom out',
    fullScreen: 'Full screen',
    fullScreenExit: 'Exit full screen',
    switchToList: 'Switch to the list',
  },

  groups: {
    title: 'Groups',
    mode: 'Group',
    byTopic: 'By topic',
    bySource: 'By source',
    empty: 'No group yet.',
    hint: 'Shows this group on the map',
    sourceHint: 'Keeps only this source on the map',
    sourceHintSelected: 'Puts every source back on the map',
    subgroupHint: 'Shows this group in this source on the map',
    showAll: (n: number) => `Show all (${n})`,
    showLess: 'Show less',
    groupA11y: (label: string, n: number) => `${label.replace(/ · /g, ', ')}, ${en.count.notes(n)}`,
    sourceA11y: (name: string, n: number, groups: number) =>
      `${name.replace(/ › /g, ', ')}, ${en.count.notes(n)}, ${en.count.groups(groups)}`,
  },

  filter: {
    title: 'Filters',
    active: (n: number) => `Filters, ${n} active`,
    space: 'Space',
    type: 'Type',
    folder: 'Folder',
    topics: 'Topics',
    media: 'Only with a picture or a video',
    expired: 'Show expired notes',
    reset: 'Reset',
  },

  sort: {
    label: 'Sort',
    byGroup: 'By group',
    byFolder: 'By folder',
    byType: 'By type',
    mostLinked: 'Most linked',
    newest: 'Newest',
  },

  section: {
    all: 'All notes',
    ungrouped: 'No group',
  },

  search: {
    prompt: 'Filter the notes',
    label: 'Search Knowledge',
    titles: 'Notes',
    inText: 'In the text',
    none: (query: string) => `Nothing for “${query}”.`,
    includeExpired: 'Search the expired notes too',
    offline: 'Text search is unavailable offline.',
    failed: 'Text search is unavailable for now.',
    showOnMap: 'Show on the map',
    clear: 'Clear the search',
  },

  fiche: {
    close: 'Close the note',
    back: 'Previous note',
    forward: 'Next note',
    created: (day: string) => `Created on ${day}`,
    validUntil: (day: string) => `Valid until ${day}`,
    expiredSince: (day: string) => `Expired since ${day}`,
    trust: {
      user: 'Written by you',
      agent: 'Written by an agent',
      'third-party': 'External source',
    },
    source: {
      session: 'session',
      pr: (ref: string) => `PR ${ref}`,
      curator: 'curation',
      mail: 'mail',
      web: 'web',
    },
    links: (n: number) => `Links (${n})`,
    similar: (n: number) => `Similar (${n})`,
    sameTopic: 'Same topic',
    missing: (n: number) => countEn(n, 'missing cited note', 'missing cited notes'),
    missingLink: 'Missing note',
    filterHint: 'Filters the map',
    externalLinks: 'External content: links are turned off.',
    truncated: 'The end of this note is too long for the app.',
    unavailable: 'This note’s text isn’t available for now.',
    notOpened: 'This note hasn’t been opened on this device yet.',
    loading: 'Loading the note',
  },

  media: {
    title: 'Pictures and videos',
    close: 'Close',
    zoomIn: 'Zoom in',
    zoomOut: 'Zoom out',
    open: (name: string) => `Open the picture ${name}`,
    play: (name: string) => `Play the video ${name}`,
    loading: 'Loading…',
    save: 'Save the video',
    imageFailed: (name: string) => `The picture ${name} isn’t available for now.`,
    videoFailed: (name: string) => `The video ${name} isn’t available for now.`,
    videoUnreadable: (name: string) => `This browser can’t play ${name}.`,
    withImage: 'with a picture',
    withVideo: 'with a video',
    withBoth: 'with a picture and a video',
  },

  relation: {
    cites: 'cites',
    citedBy: 'cited by',
    both: 'links both ways',
  },

  closeness: {
    veryClose: 'Very close',
    close: 'Close',
    near: 'Nearby',
  },

  action: {
    center: 'Centre on the map',
    neighbours: 'Show its neighbours',
    copyName: 'Copy the name',
    copyLink: 'Copy the link',
    copyCommand: 'Copy the command',
  },

  copied: {
    name: 'Name copied',
    link: 'Link copied',
    command: 'Command copied',
  },

  row: {
    created: (day: string) => `created on ${day}`,
    expired: 'expired',
  },

  state: {
    preparing: 'Preparing the map…',
    building: 'The map is being computed. The notes are already in the list.',
    disabled: 'The knowledge base isn’t turned on on the server.',
    empty: 'No note yet.',
    gone: 'Not found: this note was renamed or deleted.',
    noMatch: 'No note matches.',
    resetFilters: 'Reset the filters',
    unavailable: 'Knowledge unavailable',
    updated: (n: number) => (n > 0 ? `Map updated · ${countEn(n, 'new note', 'new notes')}` : 'Map updated'),
  },
};

const es: typeof fr = {
  title: 'Conocimiento',

  count: {
    notes: (n: number) => countEs(n, 'nota', 'notas'),
    groups: (n: number) => countEs(n, 'grupo', 'grupos'),
    links: (n: number) => countEs(n, 'enlace', 'enlaces'),
    similar: (n: number) => countEs(n, 'cercana', 'cercanas'),
  },
  summary: (notes: number, groups: number) => `${es.count.notes(notes)} · ${es.count.groups(groups)}`,

  type: {
    project: 'Proyecto',
    feedback: 'Comentario',
    fact: 'Hecho',
    reference: 'Referencia',
    decision: 'Decisión',
    howto: 'Guía práctica',
    event: 'Evento',
    person: 'Persona',
    user: 'Perfil',
    other: 'Otros',
    unknown: 'Nota',
  },

  root: {
    get assistant() {
      return assistantName();
    },
    knowledge: 'Conocimiento',
    memory: 'Memoria global',
    'memory-repos': 'Repositorios',
    'memory-folders': 'Carpetas',
    unknown: 'Otros',
  },

  view: {
    label: 'Vista',
    map: 'Mapa',
    list: 'Lista',
  },

  color: {
    label: 'Color',
    group: 'Grupo',
    type: 'Tipo',
    space: 'Espacio',
    age: 'Antigüedad',
    ungrouped: 'Sin grupo',
    otherGroups: 'Otros grupos',
    age30: 'Menos de un mes',
    age180: 'Menos de seis meses',
    age365: 'Menos de un año',
    ageOlder: 'Más de un año',
    ageUnknown: 'Sin fecha',
  },

  linksMode: {
    label: 'Enlaces mostrados',
    links: 'Enlaces',
    linksSimilar: 'Enlaces y cercanas',
  },

  map: {
    label: (notes: string, groups: string) => `Mapa, ${notes}, ${groups}.`,
    selected: (title: string) => `Nota seleccionada: ${title}.`,
    hint: 'Arrastra para girar, rueda o pellizca para hacer zoom, Alt + arrastrar para mover. Flechas para girar, Mayús + flechas para mover, + y − para hacer zoom.',
    overview: 'Vista general',
    zoomIn: 'Acercar',
    zoomOut: 'Alejar',
    fullScreen: 'Pantalla completa',
    fullScreenExit: 'Salir de pantalla completa',
    switchToList: 'Cambiar a la lista',
  },

  groups: {
    title: 'Grupos',
    mode: 'Agrupar',
    byTopic: 'Por tema',
    bySource: 'Por fuente',
    empty: 'Aún no hay grupos.',
    hint: 'Muestra este grupo en el mapa',
    sourceHint: 'Deja solo esta fuente en el mapa',
    sourceHintSelected: 'Vuelve a poner todas las fuentes en el mapa',
    subgroupHint: 'Muestra este grupo de esta fuente en el mapa',
    showAll: (n: number) => `Ver todo (${n})`,
    showLess: 'Ver menos',
    groupA11y: (label: string, n: number) => `${label.replace(/ · /g, ', ')}, ${es.count.notes(n)}`,
    sourceA11y: (name: string, n: number, groups: number) =>
      `${name.replace(/ › /g, ', ')}, ${es.count.notes(n)}, ${es.count.groups(groups)}`,
  },

  filter: {
    title: 'Filtros',
    active: (n: number) => `Filtros, ${n} ${pluralEs(n, 'activo', 'activos')}`,
    space: 'Espacio',
    type: 'Tipo',
    folder: 'Carpeta',
    topics: 'Temas',
    media: 'Solo con imagen o vídeo',
    expired: 'Mostrar notas caducadas',
    reset: 'Restablecer',
  },

  sort: {
    label: 'Ordenar',
    byGroup: 'Por grupo',
    byFolder: 'Por carpeta',
    byType: 'Por tipo',
    mostLinked: 'Las más enlazadas',
    newest: 'Las más recientes',
  },

  section: {
    all: 'Todas las notas',
    ungrouped: 'Sin grupo',
  },

  search: {
    prompt: 'Filtrar las notas',
    label: 'Buscar en Conocimiento',
    titles: 'Notas',
    inText: 'En el texto',
    none: (query: string) => `Nada para «${query}».`,
    includeExpired: 'Buscar también en las notas caducadas',
    offline: 'La búsqueda en el texto no está disponible sin conexión.',
    failed: 'La búsqueda en el texto no está disponible por ahora.',
    showOnMap: 'Ver en el mapa',
    clear: 'Borrar la búsqueda',
  },

  fiche: {
    close: 'Cerrar la nota',
    back: 'Nota anterior',
    forward: 'Nota siguiente',
    created: (day: string) => `Creada el ${day}`,
    validUntil: (day: string) => `Válida hasta el ${day}`,
    expiredSince: (day: string) => `Caducada desde el ${day}`,
    trust: {
      user: 'Escrita por ti',
      agent: 'Escrita por un agente',
      'third-party': 'Fuente externa',
    },
    source: {
      session: 'sesión',
      pr: (ref: string) => `PR ${ref}`,
      curator: 'curación',
      mail: 'correo',
      web: 'web',
    },
    links: (n: number) => `Enlaces (${n})`,
    similar: (n: number) => `Cercanas (${n})`,
    sameTopic: 'Mismo tema',
    missing: (n: number) => `${pluralEs(n, 'Falta', 'Faltan')} ${countEs(n, 'nota citada', 'notas citadas')}`,
    missingLink: 'Nota que falta',
    filterHint: 'Filtra el mapa',
    externalLinks: 'Contenido externo: los enlaces están desactivados.',
    truncated: 'El final de esta nota es demasiado largo para la app.',
    unavailable: 'El texto de esta nota no está disponible por ahora.',
    notOpened: 'Esta nota aún no se ha abierto en este dispositivo.',
    loading: 'Cargando la nota',
  },

  media: {
    title: 'Imágenes y vídeos',
    close: 'Cerrar',
    zoomIn: 'Ampliar',
    zoomOut: 'Reducir',
    open: (name: string) => `Abrir la imagen ${name}`,
    play: (name: string) => `Reproducir el vídeo ${name}`,
    loading: 'Cargando…',
    save: 'Guardar el vídeo',
    imageFailed: (name: string) => `La imagen ${name} no está disponible por ahora.`,
    videoFailed: (name: string) => `El vídeo ${name} no está disponible por ahora.`,
    videoUnreadable: (name: string) => `Este navegador no puede reproducir ${name}.`,
    withImage: 'con imagen',
    withVideo: 'con vídeo',
    withBoth: 'con imagen y vídeo',
  },

  relation: {
    cites: 'cita',
    citedBy: 'citada por',
    both: 'enlaces en ambos sentidos',
  },

  closeness: {
    veryClose: 'Muy cercana',
    close: 'Cercana',
    near: 'Vecina',
  },

  action: {
    center: 'Centrar en el mapa',
    neighbours: 'Ver notas cercanas',
    copyName: 'Copiar el nombre',
    copyLink: 'Copiar el enlace',
    copyCommand: 'Copiar el comando',
  },

  copied: {
    name: 'Nombre copiado',
    link: 'Enlace copiado',
    command: 'Comando copiado',
  },

  row: {
    created: (day: string) => `creada el ${day}`,
    expired: 'caducada',
  },

  state: {
    preparing: 'Preparando el mapa…',
    building: 'El mapa se está calculando. Las notas ya están en la lista.',
    disabled: 'La base de conocimiento no está activada en el servidor.',
    empty: 'Aún no hay notas.',
    gone: 'No encontrada: esta nota se renombró o se eliminó.',
    noMatch: 'Ninguna nota coincide.',
    resetFilters: 'Restablecer los filtros',
    unavailable: 'Conocimiento no disponible',
    updated: (n: number) => (n > 0 ? `Mapa actualizado · ${countEs(n, 'nota nueva', 'notas nuevas')}` : 'Mapa actualizado'),
  },
};

const zh: typeof fr = {
  title: '知识库',

  count: {
    notes: (n: number) => `${n} 篇笔记`,
    groups: (n: number) => `${n} 个分组`,
    links: (n: number) => `${n} 个链接`,
    similar: (n: number) => `${n} 篇相近`,
  },
  summary: (notes: number, groups: number) => `${zh.count.notes(notes)} · ${zh.count.groups(groups)}`,

  type: {
    project: '项目',
    feedback: '反馈',
    fact: '事实',
    reference: '参考',
    decision: '决策',
    howto: '操作指南',
    event: '事件',
    person: '人物',
    user: '个人资料',
    other: '其他',
    unknown: '笔记',
  },

  root: {
    get assistant() {
      return assistantName();
    },
    knowledge: '知识库',
    memory: '全局记忆',
    'memory-repos': '仓库',
    'memory-folders': '文件夹',
    unknown: '其他',
  },

  view: {
    label: '视图',
    map: '地图',
    list: '列表',
  },

  color: {
    label: '颜色',
    group: '分组',
    type: '类型',
    space: '空间',
    age: '时间',
    ungrouped: '未分组',
    otherGroups: '其他分组',
    age30: '不到一个月',
    age180: '不到六个月',
    age365: '不到一年',
    ageOlder: '一年以上',
    ageUnknown: '无日期',
  },

  linksMode: {
    label: '显示的链接',
    links: '链接',
    linksSimilar: '链接和相近笔记',
  },

  map: {
    label: (notes: string, groups: string) => `地图，${notes}，${groups}。`,
    selected: (title: string) => `已选笔记：${title}。`,
    hint: '拖动可旋转，滚轮或双指捏合可缩放，Alt + 拖动可平移。方向键旋转，Shift + 方向键平移，+ 和 − 缩放。',
    overview: '概览',
    zoomIn: '放大',
    zoomOut: '缩小',
    fullScreen: '全屏',
    fullScreenExit: '退出全屏',
    switchToList: '切换到列表',
  },

  groups: {
    title: '分组',
    mode: '分组方式',
    byTopic: '按主题',
    bySource: '按来源',
    empty: '暂无分组。',
    hint: '在地图上显示此分组',
    sourceHint: '地图上只保留此来源',
    sourceHintSelected: '在地图上恢复所有来源',
    subgroupHint: '在地图上显示此来源中的这个分组',
    showAll: (n: number) => `查看全部（${n}）`,
    showLess: '收起',
    groupA11y: (label: string, n: number) => `${label.replace(/ · /g, '，')}，${zh.count.notes(n)}`,
    sourceA11y: (name: string, n: number, groups: number) =>
      `${name.replace(/ › /g, '，')}，${zh.count.notes(n)}，${zh.count.groups(groups)}`,
  },

  filter: {
    title: '筛选',
    active: (n: number) => `筛选，${n} 个已启用`,
    space: '空间',
    type: '类型',
    folder: '文件夹',
    topics: '主题',
    media: '仅显示含图片或视频的笔记',
    expired: '显示已过期笔记',
    reset: '重置',
  },

  sort: {
    label: '排序',
    byGroup: '按分组',
    byFolder: '按文件夹',
    byType: '按类型',
    mostLinked: '链接最多',
    newest: '最新',
  },

  section: {
    all: '全部笔记',
    ungrouped: '未分组',
  },

  search: {
    prompt: '筛选笔记',
    label: '搜索知识库',
    titles: '笔记',
    inText: '正文',
    none: (query: string) => `没有找到“${query}”。`,
    includeExpired: '同时搜索已过期笔记',
    offline: '离线时无法全文搜索。',
    failed: '全文搜索暂时不可用。',
    showOnMap: '在地图上查看',
    clear: '清除搜索',
  },

  fiche: {
    close: '关闭笔记',
    back: '上一篇笔记',
    forward: '下一篇笔记',
    created: (day: string) => `创建于 ${day}`,
    validUntil: (day: string) => `有效期至 ${day}`,
    expiredSince: (day: string) => `自 ${day} 起过期`,
    trust: {
      user: '由你撰写',
      agent: '由智能体撰写',
      'third-party': '外部来源',
    },
    source: {
      session: '会话',
      pr: (ref: string) => `PR ${ref}`,
      curator: '整理',
      mail: '邮件',
      web: '网页',
    },
    links: (n: number) => `链接（${n}）`,
    similar: (n: number) => `相近（${n}）`,
    sameTopic: '同一主题',
    missing: (n: number) => `缺少 ${n} 篇被引用的笔记`,
    missingLink: '缺失的笔记',
    filterHint: '筛选地图',
    externalLinks: '外部内容：链接已停用。',
    truncated: '此笔记的结尾太长，App 无法显示。',
    unavailable: '此笔记的正文暂时不可用。',
    notOpened: '此笔记还没有在这台设备上打开过。',
    loading: '正在加载笔记',
  },

  media: {
    title: '图片和视频',
    close: '关闭',
    zoomIn: '放大',
    zoomOut: '缩小',
    open: (name: string) => `打开图片 ${name}`,
    play: (name: string) => `播放视频 ${name}`,
    loading: '正在加载…',
    save: '保存视频',
    imageFailed: (name: string) => `图片 ${name} 暂时不可用。`,
    videoFailed: (name: string) => `视频 ${name} 暂时不可用。`,
    videoUnreadable: (name: string) => `此浏览器无法播放 ${name}。`,
    withImage: '含图片',
    withVideo: '含视频',
    withBoth: '含图片和视频',
  },

  relation: {
    cites: '引用',
    citedBy: '被引用',
    both: '双向链接',
  },

  closeness: {
    veryClose: '非常相近',
    close: '相近',
    near: '邻近',
  },

  action: {
    center: '在地图上居中',
    neighbours: '查看相近笔记',
    copyName: '复制名称',
    copyLink: '复制链接',
    copyCommand: '复制命令',
  },

  copied: {
    name: '已复制名称',
    link: '已复制链接',
    command: '已复制命令',
  },

  row: {
    created: (day: string) => `创建于 ${day}`,
    expired: '已过期',
  },

  state: {
    preparing: '正在准备地图…',
    building: '地图正在计算，笔记已在列表中。',
    disabled: '服务器上未启用知识库。',
    empty: '暂无笔记。',
    gone: '找不到：此笔记已被重命名或删除。',
    noMatch: '没有匹配的笔记。',
    resetFilters: '重置筛选',
    unavailable: '知识库不可用',
    updated: (n: number) => (n > 0 ? `地图已更新 · ${n} 篇新笔记` : '地图已更新'),
  },
};

export const knowledgeCopy = localized({ fr, en, es, zh });

export type TypeWordKey = keyof typeof knowledgeCopy.type;
