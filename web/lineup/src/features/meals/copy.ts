/** The words of the Journal alimentaire (the native `Meals` and `Core` tables). */

import { assistantName, assistantPossessive, ofAssistant } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

const NBSP = ' ';
const NNBSP = ' ';

const fr = {
  title: 'Journal alimentaire',
  loading: 'Chargement du journal',
  setTarget: 'Fixer un objectif dans Mon profil',

  day: {
    today: 'Aujourd’hui',
    yesterday: 'Hier',
    previous: 'Jour précédent',
    next: 'Jour suivant',
    backToToday: 'Revenir à aujourd’hui',
    calendar: 'Calendrier',
  },

  calendar: {
    previousMonth: 'Mois précédent',
    nextMonth: 'Mois suivant',
    hasMeals: 'Repas notés',
  },

  moment: {
    label: 'Moment',
    breakfast: 'Petit-déjeuner',
    lunch: 'Déjeuner',
    snack: 'Collation',
    aperitif: 'Apéro',
    dinner: 'Dîner',
  },

  unit: {
    g: (value: string) => `${value}${NBSP}g`,
    kcal: (value: string) => `${value}${NBSP}kcal`,
    gShort: 'g',
    kcalShort: 'kcal',
    proteinShort: 'g prot',
  },

  band: {
    g: (low: string, high: string) => `${low} à ${high}${NBSP}g`,
    kcal: (low: string, high: string) => `${low} à ${high}${NBSP}kcal`,
  },

  gauge: {
    under: 'sous la cible',
    within: 'dans la cible',
    over: 'au-dessus',
    spoken: (title: string, value: string, state: string, band: string) => `${title}, ${value}, ${state} (cible ${band})`,
  },

  totals: {
    protein: 'Protéines',
    energy: 'Énergie',
    fat: (value: string) => `L ${value}${NBSP}g`,
    carbs: (value: string) => `G ${value}${NBSP}g`,
    fatSpoken: (value: string) => `Lipides${NNBSP}: ${value} grammes`,
    carbsSpoken: (value: string) => `Glucides${NNBSP}: ${value} grammes`,
  },

  status: {
    all: (n: number) => `Estimé par ${assistantName()}, ${n} repas.`,
    get none() {
      return `${assistantName()} n’a encore rien estimé.`;
    },
    partial: (byAssistant: number, meals: number) => `${assistantName()} a estimé ${byAssistant} repas sur ${meals}.`,
    mixed: (byAssistant: number, meals: number, byYou: number) => `${assistantName()} a estimé ${byAssistant} repas sur ${meals}, toi ${byYou}.`,
    user: (byYou: number, meals: number) => `Tes chiffres pour ${byYou} repas sur ${meals}.`,
  },

  action: {
    photo: 'Photo du repas',
    write: 'Noter sans photo',
    actions: 'Actions du repas',
    edit: 'Modifier',
    correct: 'Corriger l’estimation…',
    reestimate: 'Relancer l’estimation',
    openPhoto: 'Photo du repas',
    delete: 'Supprimer',
  },

  empty: {
    get today() {
      return `Une photo suffit${NNBSP}: ${assistantName()} s’occupe du reste.`;
    },
    other: 'Rien de noté ce jour-là.',
  },

  card: {
    photo: 'Photo du repas',
    photoHint: 'Ouvre la photo en plein écran.',
    recipe: (portions: string, n: number) => `Recette · ${portions} ${pluralFr(n,'portion', 'portions')}`,
    recipeOpen: (title: string) => `Ouvrir la recette ${title}`,
  },

  estimate: {
    get title() {
      return `Estimation ${ofAssistant()}`;
    },
    byUser: 'Ta correction',
    running: 'Estimation en cours…',
    unavailable: 'Estimation indisponible',
    failedKept: `La nouvelle estimation a échoué${NNBSP}: chiffres précédents.`,
    retry: 'Réessayer',
    get asked() {
      return `Estimation demandée à ${assistantName()}.`;
    },
    disabled: 'Les estimations automatiques sont désactivées sur le serveur.',
  },

  advice: {
    get title() {
      return `Avis ${ofAssistant()}`;
    },
    balanced: 'Journée équilibrée',
    unbalanced: 'Journée à rééquilibrer',
    get suggestions() {
      return `Suggestions ${ofAssistant()}`;
    },
    get running() {
      return `${assistantName()} regarde ta journée…`;
    },
    get updating() {
      return `${assistantName()} met à jour son avis…`;
    },
    stale: 'Tes repas ont changé depuis cet avis.',
    at: (time: string) => `Avis de ${time}`,
    get ask() {
      return `Demander l’avis ${ofAssistant()}`;
    },
    again: 'Redemander',
    noMeals: 'Aucun repas noté ce jour-là.',
  },

  previous: {
    title: 'Jours précédents',
    strip: 'Protéines sur 7 jours',
    empty: 'Rien sur les 30 jours d’avant.',
    row: (meals: number, protein: string, kcal: string) =>
      `${meals} repas · ${protein}${NBSP}g prot · ${kcal}${NBSP}kcal`,
    rowStates: (protein: string, energy: string) => `Protéines ${protein}, énergie ${energy}`,
    stripDay: (grams: string, state: string) => `${grams} de protéines, ${state}`,
    stripEmpty: 'Rien de noté',
    stripLabel: (day: string, value: string) => `${day}, ${value}`,
  },

  sheet: {
    titleNew: 'Nouveau repas',
    titleDay: (day: string) => `Repas · ${day}`,
    titleEdit: 'Modifier le repas',
    time: 'Heure',
    moment: 'Moment',
    text: 'Description du repas',
    placeholder: 'Quelques mots (facultatif avec une photo)',
    count: (n: number) => `${n} / 1000`,
    footnote: 'Le dessert se note avec le déjeuner ou le dîner.',
    validation: 'Une photo ou quelques mots, au moins.',
    photoAdd: 'Ajouter une photo',
    photoChoose: 'Choisir une photo',
    photoHint: 'Ou colle une image, ou dépose-la ici.',
    photoPreparing: 'Préparation de la photo…',
    photoReplace: 'Changer la photo',
    photoRemove: 'Retirer la photo',
    photoUnreadable: 'Cette image ne se lit pas. Essaie une photo JPEG ou PNG.',
    cancel: 'Annuler',
    save: 'Enregistrer',
    discardTitle: `Abandonner ce repas${NNBSP}?`,
    discardConfirm: 'Abandonner',
    discardKeep: 'Continuer la saisie',
  },

  correct: {
    title: 'Corriger l’estimation',
    protein: 'Protéines',
    kcal: 'Énergie',
    fat: 'Lipides',
    carbs: 'Glucides',
    comment: 'Commentaire',
    optional: 'Facultatif',
    get footer() {
      return `Tes chiffres remplacent ceux ${ofAssistant()} pour ce repas.`;
    },
    required: 'Protéines et énergie, au moins.',
    range: (max: string) => `Entre 0 et ${max}.`,
    cancel: 'Annuler',
    save: 'Enregistrer',
  },

  viewer: {
    title: 'Photo du repas',
    close: 'Fermer',
    zoomIn: 'Agrandir',
    zoomOut: 'Réduire',
  },

  toast: {
    deleted: 'Repas supprimé',
    undo: 'Annuler',
  },
};

const meals = (n: number) => `${n} ${pluralEn(n, 'meal', 'meals')}`;

const en: typeof fr = {
  title: 'Food journal',
  loading: 'Loading the journal',
  setTarget: 'Set a target in My profile',

  day: {
    today: 'Today',
    yesterday: 'Yesterday',
    previous: 'Previous day',
    next: 'Next day',
    backToToday: 'Back to today',
    calendar: 'Calendar',
  },

  calendar: {
    previousMonth: 'Previous month',
    nextMonth: 'Next month',
    hasMeals: 'Meals noted',
  },

  moment: {
    label: 'Moment',
    breakfast: 'Breakfast',
    lunch: 'Lunch',
    snack: 'Snack',
    aperitif: 'Aperitif',
    dinner: 'Dinner',
  },

  unit: {
    g: (value: string) => `${value}${NBSP}g`,
    kcal: (value: string) => `${value}${NBSP}kcal`,
    gShort: 'g',
    kcalShort: 'kcal',
    proteinShort: 'g protein',
  },

  band: {
    g: (low: string, high: string) => `${low} to ${high}${NBSP}g`,
    kcal: (low: string, high: string) => `${low} to ${high}${NBSP}kcal`,
  },

  gauge: {
    under: 'below target',
    within: 'on target',
    over: 'above',
    spoken: (title: string, value: string, state: string, band: string) => `${title}, ${value}, ${state} (target ${band})`,
  },

  totals: {
    protein: 'Protein',
    energy: 'Energy',
    fat: (value: string) => `F ${value}${NBSP}g`,
    carbs: (value: string) => `C ${value}${NBSP}g`,
    fatSpoken: (value: string) => `Fat: ${value} grams`,
    carbsSpoken: (value: string) => `Carbs: ${value} grams`,
  },

  status: {
    all: (n: number) => `Estimated by ${assistantName()}, ${meals(n)}.`,
    get none() {
      return `${assistantName()} hasn’t estimated anything yet.`;
    },
    partial: (byAssistant: number, total: number) => `${assistantName()} estimated ${byAssistant} of ${meals(total)}.`,
    mixed: (byAssistant: number, total: number, byYou: number) =>
      `${assistantName()} estimated ${byAssistant} of ${meals(total)}, you ${byYou}.`,
    user: (byYou: number, total: number) => `Your figures for ${byYou} of ${meals(total)}.`,
  },

  action: {
    photo: 'Meal photo',
    write: 'Note without a photo',
    actions: 'Meal actions',
    edit: 'Edit',
    correct: 'Correct the estimate…',
    reestimate: 'Estimate again',
    openPhoto: 'Meal photo',
    delete: 'Delete',
  },

  empty: {
    get today() {
      return `A photo is enough: ${assistantName()} takes care of the rest.`;
    },
    other: 'Nothing noted that day.',
  },

  card: {
    photo: 'Meal photo',
    photoHint: 'Open the photo full screen.',
    recipe: (portions: string, n: number) => `Recipe · ${portions} ${pluralEn(n, 'portion', 'portions')}`,
    recipeOpen: (title: string) => `Open the recipe ${title}`,
  },

  estimate: {
    get title() {
      return `${assistantPossessive()} estimate`;
    },
    byUser: 'Your correction',
    running: 'Estimating…',
    unavailable: 'Estimate unavailable',
    failedKept: 'The new estimate failed: previous figures.',
    retry: 'Try again',
    get asked() {
      return `Estimate asked of ${assistantName()}.`;
    },
    disabled: 'Automatic estimates are turned off on the server.',
  },

  advice: {
    get title() {
      return `${assistantPossessive()} advice`;
    },
    balanced: 'Balanced day',
    unbalanced: 'Day to rebalance',
    get suggestions() {
      return `${assistantPossessive()} suggestions`;
    },
    get running() {
      return `${assistantName()} is looking at your day…`;
    },
    get updating() {
      return `${assistantName()} is updating the advice…`;
    },
    stale: 'Your meals have changed since this advice.',
    at: (time: string) => `Advice from ${time}`,
    get ask() {
      return `Ask for ${assistantPossessive()} advice`;
    },
    again: 'Ask again',
    noMeals: 'No meals noted that day.',
  },

  previous: {
    title: 'Previous days',
    strip: 'Protein over 7 days',
    empty: 'Nothing in the 30 days before.',
    row: (count: number, protein: string, kcal: string) =>
      `${meals(count)} · ${protein}${NBSP}g protein · ${kcal}${NBSP}kcal`,
    rowStates: (protein: string, energy: string) => `Protein ${protein}, energy ${energy}`,
    stripDay: (grams: string, state: string) => `${grams} of protein, ${state}`,
    stripEmpty: 'Nothing noted',
    stripLabel: (day: string, value: string) => `${day}, ${value}`,
  },

  sheet: {
    titleNew: 'New meal',
    titleDay: (day: string) => `Meal · ${day}`,
    titleEdit: 'Edit the meal',
    time: 'Time',
    moment: 'Moment',
    text: 'Meal description',
    placeholder: 'A few words (optional with a photo)',
    count: (n: number) => `${n} / 1000`,
    footnote: 'Dessert goes with lunch or dinner.',
    validation: 'A photo or a few words, at least.',
    photoAdd: 'Add a photo',
    photoChoose: 'Choose a photo',
    photoHint: 'Or paste an image, or drop it here.',
    photoPreparing: 'Preparing the photo…',
    photoReplace: 'Change the photo',
    photoRemove: 'Remove the photo',
    photoUnreadable: 'This image can’t be read. Try a JPEG or PNG photo.',
    cancel: 'Cancel',
    save: 'Save',
    discardTitle: 'Discard this meal?',
    discardConfirm: 'Discard',
    discardKeep: 'Keep editing',
  },

  correct: {
    title: 'Correct the estimate',
    protein: 'Protein',
    kcal: 'Energy',
    fat: 'Fat',
    carbs: 'Carbs',
    comment: 'Comment',
    optional: 'Optional',
    get footer() {
      return `Your figures replace ${assistantPossessive()} for this meal.`;
    },
    required: 'Protein and energy, at least.',
    range: (max: string) => `Between 0 and ${max}.`,
    cancel: 'Cancel',
    save: 'Save',
  },

  viewer: {
    title: 'Meal photo',
    close: 'Close',
    zoomIn: 'Zoom in',
    zoomOut: 'Zoom out',
  },

  toast: {
    deleted: 'Meal deleted',
    undo: 'Undo',
  },
};

const comidas = (n: number) => `${n} ${pluralEs(n, 'comida', 'comidas')}`;

const es: typeof fr = {
  title: 'Diario de comidas',
  loading: 'Cargando el diario',
  setTarget: 'Fijar un objetivo en Mi perfil',

  day: {
    today: 'Hoy',
    yesterday: 'Ayer',
    previous: 'Día anterior',
    next: 'Día siguiente',
    backToToday: 'Volver a hoy',
    calendar: 'Calendario',
  },

  calendar: {
    previousMonth: 'Mes anterior',
    nextMonth: 'Mes siguiente',
    hasMeals: 'Comidas anotadas',
  },

  moment: {
    label: 'Momento',
    breakfast: 'Desayuno',
    lunch: 'Almuerzo',
    snack: 'Tentempié',
    aperitif: 'Aperitivo',
    dinner: 'Cena',
  },

  unit: {
    g: (value: string) => `${value}${NBSP}g`,
    kcal: (value: string) => `${value}${NBSP}kcal`,
    gShort: 'g',
    kcalShort: 'kcal',
    proteinShort: 'g de proteínas',
  },

  band: {
    g: (low: string, high: string) => `${low} a ${high}${NBSP}g`,
    kcal: (low: string, high: string) => `${low} a ${high}${NBSP}kcal`,
  },

  gauge: {
    under: 'por debajo del objetivo',
    within: 'dentro del objetivo',
    over: 'por encima',
    spoken: (title: string, value: string, state: string, band: string) => `${title}, ${value}, ${state} (objetivo ${band})`,
  },

  totals: {
    protein: 'Proteínas',
    energy: 'Energía',
    fat: (value: string) => `G ${value}${NBSP}g`,
    carbs: (value: string) => `C ${value}${NBSP}g`,
    fatSpoken: (value: string) => `Grasas: ${value} gramos`,
    carbsSpoken: (value: string) => `Carbohidratos: ${value} gramos`,
  },

  status: {
    all: (n: number) => `Todas las comidas estimadas por ${assistantName()} (${n}).`,
    get none() {
      return `${assistantName()} aún no ha estimado nada.`;
    },
    partial: (byAssistant: number, total: number) =>
      `Comidas estimadas por ${assistantName()}: ${byAssistant} de ${total}.`,
    mixed: (byAssistant: number, total: number, byYou: number) =>
      `Comidas estimadas por ${assistantName()}: ${byAssistant} de ${total}; por ti: ${byYou}.`,
    user: (byYou: number, total: number) => `Comidas con tus cifras: ${byYou} de ${total}.`,
  },

  action: {
    photo: 'Foto de la comida',
    write: 'Anotar sin foto',
    actions: 'Acciones de la comida',
    edit: 'Editar',
    correct: 'Corregir la estimación…',
    reestimate: 'Volver a estimar',
    openPhoto: 'Foto de la comida',
    delete: 'Eliminar',
  },

  empty: {
    get today() {
      return `Basta con una foto: ${assistantName()} se encarga del resto.`;
    },
    other: 'Nada anotado ese día.',
  },

  card: {
    photo: 'Foto de la comida',
    photoHint: 'Abre la foto a pantalla completa.',
    recipe: (portions: string, n: number) => `Receta · ${portions} ${pluralEs(n, 'ración', 'raciones')}`,
    recipeOpen: (title: string) => `Abrir la receta ${title}`,
  },

  estimate: {
    get title() {
      return `Estimación de ${assistantName()}`;
    },
    byUser: 'Tu corrección',
    running: 'Estimando…',
    unavailable: 'Estimación no disponible',
    failedKept: 'La nueva estimación ha fallado: cifras anteriores.',
    retry: 'Reintentar',
    get asked() {
      return `Estimación pedida a ${assistantName()}.`;
    },
    disabled: 'Las estimaciones automáticas están desactivadas en el servidor.',
  },

  advice: {
    get title() {
      return `Opinión de ${assistantName()}`;
    },
    balanced: 'Día equilibrado',
    unbalanced: 'Día por reequilibrar',
    get suggestions() {
      return `Sugerencias de ${assistantName()}`;
    },
    get running() {
      return `${assistantName()} está mirando tu día…`;
    },
    get updating() {
      return `${assistantName()} está actualizando su opinión…`;
    },
    stale: 'Tus comidas han cambiado desde esta opinión.',
    at: (time: string) => `Opinión de las ${time}`,
    get ask() {
      return `Pedir la opinión de ${assistantName()}`;
    },
    again: 'Volver a preguntar',
    noMeals: 'Ninguna comida anotada ese día.',
  },

  previous: {
    title: 'Días anteriores',
    strip: 'Proteínas en 7 días',
    empty: 'Nada en los 30 días anteriores.',
    row: (count: number, protein: string, kcal: string) =>
      `${comidas(count)} · ${protein}${NBSP}g de proteínas · ${kcal}${NBSP}kcal`,
    rowStates: (protein: string, energy: string) => `Proteínas ${protein}, energía ${energy}`,
    stripDay: (grams: string, state: string) => `${grams} de proteínas, ${state}`,
    stripEmpty: 'Nada anotado',
    stripLabel: (day: string, value: string) => `${day}, ${value}`,
  },

  sheet: {
    titleNew: 'Nueva comida',
    titleDay: (day: string) => `Comida · ${day}`,
    titleEdit: 'Editar la comida',
    time: 'Hora',
    moment: 'Momento',
    text: 'Descripción de la comida',
    placeholder: 'Unas palabras (opcional con foto)',
    count: (n: number) => `${n} / 1000`,
    footnote: 'El postre se anota con la comida o la cena.',
    validation: 'Al menos una foto o unas palabras.',
    photoAdd: 'Añadir una foto',
    photoChoose: 'Elegir una foto',
    photoHint: 'O pega una imagen, o suéltala aquí.',
    photoPreparing: 'Preparando la foto…',
    photoReplace: 'Cambiar la foto',
    photoRemove: 'Quitar la foto',
    photoUnreadable: 'No se puede leer esta imagen. Prueba con una foto JPEG o PNG.',
    cancel: 'Cancelar',
    save: 'Guardar',
    discardTitle: '¿Descartar esta comida?',
    discardConfirm: 'Descartar',
    discardKeep: 'Seguir editando',
  },

  correct: {
    title: 'Corregir la estimación',
    protein: 'Proteínas',
    kcal: 'Energía',
    fat: 'Grasas',
    carbs: 'Carbohidratos',
    comment: 'Comentario',
    optional: 'Opcional',
    get footer() {
      return `Tus cifras sustituyen a las de ${assistantName()} para esta comida.`;
    },
    required: 'Proteínas y energía, como mínimo.',
    range: (max: string) => `Entre 0 y ${max}.`,
    cancel: 'Cancelar',
    save: 'Guardar',
  },

  viewer: {
    title: 'Foto de la comida',
    close: 'Cerrar',
    zoomIn: 'Ampliar',
    zoomOut: 'Reducir',
  },

  toast: {
    deleted: 'Comida eliminada',
    undo: 'Deshacer',
  },
};

const zh: typeof fr = {
  title: '饮食日志',
  loading: '正在加载日志',
  setTarget: '在“我的资料”中设置目标',

  day: {
    today: '今天',
    yesterday: '昨天',
    previous: '前一天',
    next: '后一天',
    backToToday: '回到今天',
    calendar: '日历',
  },

  calendar: {
    previousMonth: '上个月',
    nextMonth: '下个月',
    hasMeals: '有记录的餐',
  },

  moment: {
    label: '时段',
    breakfast: '早餐',
    lunch: '午餐',
    snack: '加餐',
    aperitif: '开胃小食',
    dinner: '晚餐',
  },

  unit: {
    g: (value: string) => `${value}${NBSP}克`,
    kcal: (value: string) => `${value}${NBSP}千卡`,
    gShort: '克',
    kcalShort: '千卡',
    proteinShort: '克蛋白质',
  },

  band: {
    g: (low: string, high: string) => `${low} 至 ${high}${NBSP}克`,
    kcal: (low: string, high: string) => `${low} 至 ${high}${NBSP}千卡`,
  },

  gauge: {
    under: '低于目标',
    within: '在目标范围内',
    over: '高于目标',
    spoken: (title: string, value: string, state: string, band: string) => `${title}，${value}，${state}（目标 ${band}）`,
  },

  totals: {
    protein: '蛋白质',
    energy: '能量',
    fat: (value: string) => `脂肪 ${value}${NBSP}克`,
    carbs: (value: string) => `碳水 ${value}${NBSP}克`,
    fatSpoken: (value: string) => `脂肪：${value} 克`,
    carbsSpoken: (value: string) => `碳水化合物：${value} 克`,
  },

  status: {
    all: (n: number) => `${assistantName()}已估算全部 ${n} 餐。`,
    get none() {
      return `${assistantName()}还没有估算任何内容。`;
    },
    partial: (byAssistant: number, total: number) => `${total} 餐中${assistantName()}估算了 ${byAssistant} 餐。`,
    mixed: (byAssistant: number, total: number, byYou: number) =>
      `${total} 餐中${assistantName()}估算了 ${byAssistant} 餐，你填写了 ${byYou} 餐。`,
    user: (byYou: number, total: number) => `${total} 餐中有 ${byYou} 餐用的是你的数值。`,
  },

  action: {
    photo: '餐食照片',
    write: '不拍照记录',
    actions: '餐食操作',
    edit: '编辑',
    correct: '修正估算…',
    reestimate: '重新估算',
    openPhoto: '餐食照片',
    delete: '删除',
  },

  empty: {
    get today() {
      return `拍张照片就够了：剩下的交给${assistantName()}。`;
    },
    other: '那天没有记录。',
  },

  card: {
    photo: '餐食照片',
    photoHint: '全屏打开照片。',
    recipe: (portions: string, _n: number) => `食谱 · ${portions} 份`,
    recipeOpen: (title: string) => `打开食谱 ${title}`,
  },

  estimate: {
    get title() {
      return `${assistantName()}的估算`;
    },
    byUser: '你的修正',
    running: '正在估算…',
    unavailable: '估算不可用',
    failedKept: '新的估算失败：保留之前的数值。',
    retry: '重试',
    get asked() {
      return `已请${assistantName()}估算。`;
    },
    disabled: '服务器上已关闭自动估算。',
  },

  advice: {
    get title() {
      return `${assistantName()}的建议`;
    },
    balanced: '均衡的一天',
    unbalanced: '需要调整的一天',
    get suggestions() {
      return `${assistantName()}的提议`;
    },
    get running() {
      return `${assistantName()}正在查看你的一天…`;
    },
    get updating() {
      return `${assistantName()}正在更新建议…`;
    },
    stale: '这条建议之后，你的餐食有了变化。',
    at: (time: string) => `${time} 的建议`,
    get ask() {
      return `征求${assistantName()}的建议`;
    },
    again: '重新询问',
    noMeals: '那天没有记录餐食。',
  },

  previous: {
    title: '前几天',
    strip: '7 天蛋白质',
    empty: '之前 30 天没有记录。',
    row: (count: number, protein: string, kcal: string) =>
      `${count} 餐 · 蛋白质 ${protein}${NBSP}克 · ${kcal}${NBSP}千卡`,
    rowStates: (protein: string, energy: string) => `蛋白质${protein}，能量${energy}`,
    stripDay: (grams: string, state: string) => `蛋白质 ${grams}，${state}`,
    stripEmpty: '没有记录',
    stripLabel: (day: string, value: string) => `${day}，${value}`,
  },

  sheet: {
    titleNew: '新的一餐',
    titleDay: (day: string) => `餐食 · ${day}`,
    titleEdit: '编辑餐食',
    time: '时间',
    moment: '时段',
    text: '餐食描述',
    placeholder: '简单描述（有照片时可不填）',
    count: (n: number) => `${n} / 1000`,
    footnote: '甜点记在午餐或晚餐里。',
    validation: '至少需要一张照片或几句描述。',
    photoAdd: '添加照片',
    photoChoose: '选择照片',
    photoHint: '也可以粘贴图片，或拖放到这里。',
    photoPreparing: '正在准备照片…',
    photoReplace: '更换照片',
    photoRemove: '移除照片',
    photoUnreadable: '无法读取这张图片。试试 JPEG 或 PNG 格式的照片。',
    cancel: '取消',
    save: '保存',
    discardTitle: '放弃这一餐？',
    discardConfirm: '放弃',
    discardKeep: '继续编辑',
  },

  correct: {
    title: '修正估算',
    protein: '蛋白质',
    kcal: '能量',
    fat: '脂肪',
    carbs: '碳水化合物',
    comment: '备注',
    optional: '可选',
    get footer() {
      return `你的数值会替换${assistantName()}为这一餐估算的数值。`;
    },
    required: '至少填写蛋白质和能量。',
    range: (max: string) => `介于 0 和 ${max} 之间。`,
    cancel: '取消',
    save: '保存',
  },

  viewer: {
    title: '餐食照片',
    close: '关闭',
    zoomIn: '放大',
    zoomOut: '缩小',
  },

  toast: {
    deleted: '餐食已删除',
    undo: '撤销',
  },
};

export const mealsCopy = localized({ fr, en, es, zh });
