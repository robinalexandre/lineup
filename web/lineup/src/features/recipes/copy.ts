/**
 * The words of Recettes and Guides (the native `Recipes` table, and `Timers` for the step
 * timers). ` ` is the narrow no-break space before ? ! : ; and inside « », ` ` the
 * no-break space between a number and its unit.
 */

import type { GuideKind } from '../../api/guides';
import type { MealMoment } from '../../api/meals';
import { assistantName, ofAssistant } from '../../shared/assistant';
import { localized, pluralEn, pluralEs, pluralFr } from '../../shared/i18n';

type StepsKind = Exclude<GuideKind, 'workout'>;

const byKind = (kind: StepsKind, recipe: string, guide: string) => (kind === 'guide' ? guide : recipe);

/** "45 s", "5 min", "7 min 30", "1 h", "1 h 05" (HubCore `Formatters.duration`). */
export function durationText(seconds: number): string {
  const total = Math.max(0, Math.round(seconds));
  if (total < 60) return `${total} s`;
  const minutes = Math.floor(total / 60);
  const rest = total % 60;
  if (minutes < 60) return rest > 0 ? `${minutes} min ${String(rest).padStart(2, '0')}` : `${minutes} min`;
  const hours = Math.floor(minutes / 60);
  const left = minutes % 60;
  return left > 0 ? `${hours} h ${String(left).padStart(2, '0')}` : `${hours} h`;
}

const fr = {
  recipes: 'Recettes',
  guides: 'Pas à pas',
  listTitle: (kind: StepsKind) => byKind(kind, 'Recettes', 'Pas à pas'),
  kicker: (kind: StepsKind) => byKind(kind, 'Recette', 'Guide'),
  checklistTitle: (kind: StepsKind) => byKind(kind, 'Ingrédients', 'Matériel'),

  guideIntro: 'Des instructions étape par étape pour tout ce qui n’est ni une recette ni une séance : détartrer la machine à café, changer un robinet, installer un appareil. Tu les suis une étape à la fois. Pour ce qui dure des jours ou des semaines, utilise Projets.',
  get empty() {
    return `Rien ici pour l’instant : demande à ${assistantName()}.`;
  },
  start: 'Commencer pas à pas',
  startShort: 'Commencer',
  resume: 'Reprendre pas à pas',
  resumeShort: 'Reprendre',
  restart: 'Recommencer au début',
  stopStepper: 'Arrêter le pas à pas',
  stepsTitle: 'Étapes',
  timersTitle: 'Minuteurs en cours',
  steps: (n: number) => `${n} ${pluralFr(n,'étape', 'étapes')}`,
  stepPosition: (n: number, total: number) => `Étape ${n} sur ${total}`,
  stepNumber: (n: number) => `Étape ${n}`,
  inProgress: (n: number) => `En cours · étape ${n}`,
  duration: (minutes: number) => durationText(minutes * 60),

  checklist: {
    uncheckAll: 'Tout décocher',
    empty: 'Rien à préparer.',
    count: (n: number, total: number) => `${n} sur ${total}`,
  },

  /** Web only: the overview's quantities for another number of servings. */
  scale: {
    label: 'Quantités pour',
    less: 'Une portion de moins',
    more: 'Une portion de plus',
    recipeMakes: (servings: string) => `La recette est écrite pour ${servings}.`,
    reset: 'Revenir aux quantités de la recette',
  },

  stepper: {
    previous: 'Précédent',
    next: 'Suivant',
    finish: 'Terminé',
    get noSteps() {
      return `Pas encore d’étapes : demande à ${assistantName()} de les écrire.`;
    },
    progress: 'Progression',
    close: 'Fermer',
    done: (kind: StepsKind) => byKind(kind, 'Bon appétit !', 'C’est fait !'),
    goTo: (n: number) => `Aller à l’étape ${n}`,
  },

  timer: {
    button: (duration: string, label: string) => `${duration} · ${label}`,
    spoken: (label: string, duration: string) => `Lancer le minuteur ${label}, ${duration}`,
    alreadyRunning: (label: string) => `« ${label} » tourne déjà.`,
    expired: (label: string) => `${label} : c’est l’heure !`,
    stop: 'Arrêter',
    pause: 'Pause',
    resume: 'Reprendre',
    addMinute: '+1 min',
    addMinuteSpoken: 'Ajouter une minute',
    cancel: 'Annuler le minuteur',
    stepLabel: (n: number) => `Étape ${n}`,
  },

  action: {
    more: 'Plus',
    addMeal: 'Ajouter comme repas',
    edit: 'Modifier',
    get askAssistant() {
      return `Demander à ${assistantName()}`;
    },
    see: 'Voir',
    delete: (kind: StepsKind) => byKind(kind, 'Supprimer la recette', 'Supprimer le guide'),
    deleteConfirm: 'Supprimer',
  },

  delete: {
    title: (kind: StepsKind) => byKind(kind, 'Supprimer cette recette ?', 'Supprimer ce guide ?'),
    message: (kind: StepsKind) =>
      byKind(
        kind,
        `Elle reste 30 jours dans la corbeille : ${assistantName()} peut la remettre si tu le lui demandes.`,
        `Il reste 30 jours dans la corbeille : ${assistantName()} peut le remettre si tu le lui demandes.`,
      ),
  },

  toast: {
    deleted: (kind: StepsKind) => byKind(kind, 'Recette supprimée', 'Guide supprimé'),
    saved: (kind: StepsKind) => byKind(kind, 'Recette enregistrée', 'Guide enregistré'),
    mealAdded: (title: string) => `Ajouté au journal : ${title}`,
    get asked() {
      return `Demande envoyée : ${assistantName()} répond dans le chat.`;
    },
    undo: 'Annuler',
  },

  meal: {
    title: 'Ajouter comme repas',
    portions: 'Portions mangées',
    portion: (value: string, amount: number) => `${value} ${pluralFr(amount,'portion', 'portions')}`,
    makes: (servings: string) => `La recette fait : ${servings}`,
    when: 'Quand',
    date: 'Jour',
    time: 'Heure',
    moment: 'Moment',
    get footnote() {
      return `${assistantName()} estime la part mangée d’après les ingrédients de la recette.`;
    },
    save: 'Ajouter',
    less: 'Une demi-portion de moins',
    more: 'Une demi-portion de plus',
  },

  moments: {
    breakfast: 'Petit-déjeuner',
    lunch: 'Déjeuner',
    snack: 'Collation',
    aperitif: 'Apéro',
    dinner: 'Dîner',
  } satisfies Record<MealMoment, string>,

  edit: {
    title: (kind: StepsKind) => byKind(kind, 'Modifier la recette', 'Modifier le guide'),
    name: 'Titre',
    servings: 'Portions',
    servingsPlaceholder: '4 personnes',
    duration: 'Durée totale',
    durationNone: 'Non précisée',
    durationLess: 'Cinq minutes de moins',
    durationMore: 'Cinq minutes de plus',
    description: 'Description',
    addIngredient: 'Ajouter un ingrédient',
    addStep: 'Ajouter une étape',
    ingredient: (n: number) => `Ingrédient ${n}`,
    ingredientName: 'Ingrédient',
    quantity: 'Quantité',
    group: 'Groupe (facultatif)',
    stepTitle: 'Titre (facultatif)',
    stepText: 'Ce qu’il faut faire',
    timer: 'Minuteur',
    timerMinutes: 'Minutes',
    timerSeconds: 'Secondes',
    timerLabel: 'Nom du minuteur',
    moveUp: 'Monter',
    moveDown: 'Descendre',
    remove: 'Retirer',
    currentVersion: 'Version enregistrée ailleurs',
    useCurrent: 'Reprendre cette version',
    save: 'Enregistrer',
    cancel: 'Annuler',
    error: {
      title: 'Un titre, au moins.',
      steps: 'Une étape, au moins.',
      step: 'Chaque étape dit ce qu’il faut faire.',
      ingredient: 'Chaque ingrédient a un nom.',
    },
    discardTitle: 'Abandonner les modifications ?',
    discardConfirm: 'Abandonner',
    discardKeep: 'Continuer la saisie',
  },

  ask: {
    subject: 'Que veux-tu faire ?',
    subjectHint: 'Détartrer la machine à café',
    guidePrompt: (subject: string) => `Écris-moi un guide pas à pas : ${subject}. Enregistre-le dans mes guides.`,
    get title() {
      return `Demander à ${assistantName()}`;
    },
    ingredients: 'Ingrédients',
    ingredientPlaceholder: 'Courgette, feta…',
    add: 'Ajouter',
    remove: (name: string) => `Retirer ${name}`,
    options: 'Options',
    count: 'Nombre de recettes',
    fewer: 'Une recette de moins',
    more: 'Une recette de plus',
    maxTime: 'Temps maximum',
    servings: 'Personnes',
    any: 'Peu importe',
    get message() {
      return `Message à ${assistantName()}`;
    },
    rewrite: 'Réécrire d’après les options',
    get footnote() {
      return `${assistantName()} répond dans le chat ; les recettes enregistrées arrivent ici.`;
    },
    send: 'Envoyer',
    counter: (n: string, limit: string) => `${n} sur ${limit}`,
    /** Web only: the server has no chat to answer in (`503 disabled`). */
    get disabled() {
      return `Aucun chat n’est branché sur le serveur : ${assistantName()} ne peut pas répondre.`;
    },
    prompt: {
      oneFree: 'Propose-moi une recette.',
      manyFree: (n: number) => `Propose-moi ${n} recettes.`,
      one: (list: string) => `Propose-moi une recette avec : ${list}.`,
      many: (n: number, list: string) => `Propose-moi ${n} recettes avec : ${list}.`,
      time: (minutes: number) => `${minutes} minutes maximum.`,
      servings: (n: number) => `Pour ${n} personnes.`,
      saveOne: 'Enregistre-la dans mes recettes.',
      saveMany: 'Enregistre-les dans mes recettes.',
      and: ' et ',
    },
  },

  assistant: {
    get runningGuide() {
      return `${assistantName()} écrit ton guide…`;
    },
    doneGuide: 'Ton guide est prêt.',
    get running() {
      return `${assistantName()} cherche des recettes…`;
    },
    done: (n: number) => `${n} ${pluralFr(n,`nouvelle recette ${ofAssistant()}`, `nouvelles recettes ${ofAssistant()}`)}`,
    get doneNone() {
      return `${assistantName()} a répondu dans le chat.`;
    },
    get failed() {
      return `${assistantName()} n’a pas pu répondre : regarde le chat.`;
    },
    dismiss: 'Fermer',
  },
};

const en: typeof fr = {
  recipes: 'Recipes',
  guides: 'Guides',
  listTitle: (kind: StepsKind) => byKind(kind, 'Recipes', 'Guides'),
  kicker: (kind: StepsKind) => byKind(kind, 'Recipe', 'Guide'),
  checklistTitle: (kind: StepsKind) => byKind(kind, 'Ingredients', 'Equipment'),

  guideIntro: 'Step-by-step instructions for anything that isn’t a recipe or a workout: descale the coffee machine, fit a tap, set up a device. You follow them one step at a time. For something that runs over days or weeks, use Projects.',
  get empty() {
    return `Nothing here yet: ask ${assistantName()}.`;
  },
  start: 'Start step by step',
  startShort: 'Start',
  resume: 'Resume step by step',
  resumeShort: 'Resume',
  restart: 'Start over',
  stopStepper: 'Stop step by step',
  stepsTitle: 'Steps',
  timersTitle: 'Running timers',
  steps: (n: number) => `${n} ${pluralEn(n, 'step', 'steps')}`,
  stepPosition: (n: number, total: number) => `Step ${n} of ${total}`,
  stepNumber: (n: number) => `Step ${n}`,
  inProgress: (n: number) => `In progress · step ${n}`,
  duration: (minutes: number) => durationText(minutes * 60),

  checklist: {
    uncheckAll: 'Uncheck all',
    empty: 'Nothing to prepare.',
    count: (n: number, total: number) => `${n} of ${total}`,
  },

  scale: {
    label: 'Quantities for',
    less: 'One serving less',
    more: 'One serving more',
    recipeMakes: (servings: string) => `The recipe is written for ${servings}.`,
    reset: 'Back to the recipe’s quantities',
  },

  stepper: {
    previous: 'Previous',
    next: 'Next',
    finish: 'Done',
    get noSteps() {
      return `No steps yet: ask ${assistantName()} to write them.`;
    },
    progress: 'Progress',
    close: 'Close',
    done: (kind: StepsKind) => byKind(kind, 'Enjoy your meal!', 'All done!'),
    goTo: (n: number) => `Go to step ${n}`,
  },

  timer: {
    button: (duration: string, label: string) => `${duration} · ${label}`,
    spoken: (label: string, duration: string) => `Start the ${label} timer, ${duration}`,
    alreadyRunning: (label: string) => `“${label}” is already running.`,
    expired: (label: string) => `${label}: time’s up!`,
    stop: 'Stop',
    pause: 'Pause',
    resume: 'Resume',
    addMinute: '+1 min',
    addMinuteSpoken: 'Add one minute',
    cancel: 'Cancel the timer',
    stepLabel: (n: number) => `Step ${n}`,
  },

  action: {
    more: 'More',
    addMeal: 'Add as a meal',
    edit: 'Edit',
    get askAssistant() {
      return `Ask ${assistantName()}`;
    },
    see: 'View',
    delete: (kind: StepsKind) => byKind(kind, 'Delete the recipe', 'Delete the guide'),
    deleteConfirm: 'Delete',
  },

  delete: {
    title: (kind: StepsKind) => byKind(kind, 'Delete this recipe?', 'Delete this guide?'),
    message: (_kind: StepsKind) =>
      `It stays in the bin for 30 days: ${assistantName()} can bring it back if you ask.`,
  },

  toast: {
    deleted: (kind: StepsKind) => byKind(kind, 'Recipe deleted', 'Guide deleted'),
    saved: (kind: StepsKind) => byKind(kind, 'Recipe saved', 'Guide saved'),
    mealAdded: (title: string) => `Added to the journal: ${title}`,
    get asked() {
      return `Request sent: ${assistantName()} answers in the chat.`;
    },
    undo: 'Undo',
  },

  meal: {
    title: 'Add as a meal',
    portions: 'Servings eaten',
    portion: (value: string, amount: number) => `${value} ${pluralEn(amount, 'serving', 'servings')}`,
    makes: (servings: string) => `The recipe makes: ${servings}`,
    when: 'When',
    date: 'Day',
    time: 'Time',
    moment: 'Meal',
    get footnote() {
      return `${assistantName()} estimates the share eaten from the recipe’s ingredients.`;
    },
    save: 'Add',
    less: 'Half a serving less',
    more: 'Half a serving more',
  },

  moments: {
    breakfast: 'Breakfast',
    lunch: 'Lunch',
    snack: 'Snack',
    aperitif: 'Aperitif',
    dinner: 'Dinner',
  },

  edit: {
    title: (kind: StepsKind) => byKind(kind, 'Edit the recipe', 'Edit the guide'),
    name: 'Title',
    servings: 'Servings',
    servingsPlaceholder: '4 people',
    duration: 'Total time',
    durationNone: 'Not set',
    durationLess: 'Five minutes less',
    durationMore: 'Five minutes more',
    description: 'Description',
    addIngredient: 'Add an ingredient',
    addStep: 'Add a step',
    ingredient: (n: number) => `Ingredient ${n}`,
    ingredientName: 'Ingredient',
    quantity: 'Quantity',
    group: 'Group (optional)',
    stepTitle: 'Title (optional)',
    stepText: 'What to do',
    timer: 'Timer',
    timerMinutes: 'Minutes',
    timerSeconds: 'Seconds',
    timerLabel: 'Timer name',
    moveUp: 'Move up',
    moveDown: 'Move down',
    remove: 'Remove',
    currentVersion: 'Version saved elsewhere',
    useCurrent: 'Use this version',
    save: 'Save',
    cancel: 'Cancel',
    error: {
      title: 'A title, at least.',
      steps: 'One step, at least.',
      step: 'Each step says what to do.',
      ingredient: 'Each ingredient has a name.',
    },
    discardTitle: 'Discard the changes?',
    discardConfirm: 'Discard',
    discardKeep: 'Keep editing',
  },

  ask: {
    subject: 'What do you want to do?',
    subjectHint: 'Descale the coffee machine',
    guidePrompt: (subject: string) => `Write me a step-by-step guide: ${subject}. Save it in my guides.`,
    get title() {
      return `Ask ${assistantName()}`;
    },
    ingredients: 'Ingredients',
    ingredientPlaceholder: 'Courgette, feta…',
    add: 'Add',
    remove: (name: string) => `Remove ${name}`,
    options: 'Options',
    count: 'Number of recipes',
    fewer: 'One recipe fewer',
    more: 'One recipe more',
    maxTime: 'Maximum time',
    servings: 'People',
    any: 'Any',
    get message() {
      return `Message to ${assistantName()}`;
    },
    rewrite: 'Rewrite from the options',
    get footnote() {
      return `${assistantName()} answers in the chat; the saved recipes show up here.`;
    },
    send: 'Send',
    counter: (n: string, limit: string) => `${n} of ${limit}`,
    get disabled() {
      return `No chat is connected to the server: ${assistantName()} can’t answer.`;
    },
    prompt: {
      oneFree: 'Suggest a recipe.',
      manyFree: (n: number) => `Suggest ${n} recipes.`,
      one: (list: string) => `Suggest a recipe with ${list}.`,
      many: (n: number, list: string) => `Suggest ${n} recipes with ${list}.`,
      time: (minutes: number) => `${minutes} minutes maximum.`,
      servings: (n: number) => `For ${n} people.`,
      saveOne: 'Save it to my recipes.',
      saveMany: 'Save them to my recipes.',
      and: ' and ',
    },
  },

  assistant: {
    get runningGuide() {
      return `${assistantName()} is writing your guide…`;
    },
    doneGuide: 'Your guide is ready.',
    get running() {
      return `${assistantName()} is looking for recipes…`;
    },
    done: (n: number) => `${n} new ${pluralEn(n, 'recipe', 'recipes')} from ${assistantName()}`,
    get doneNone() {
      return `${assistantName()} answered in the chat.`;
    },
    get failed() {
      return `${assistantName()} couldn’t answer: check the chat.`;
    },
    dismiss: 'Close',
  },
};

const es: typeof fr = {
  recipes: 'Recetas',
  guides: 'Guías',
  listTitle: (kind: StepsKind) => byKind(kind, 'Recetas', 'Guías'),
  kicker: (kind: StepsKind) => byKind(kind, 'Receta', 'Guía'),
  checklistTitle: (kind: StepsKind) => byKind(kind, 'Ingredientes', 'Material'),

  guideIntro: 'Instrucciones paso a paso para todo lo que no es una receta ni un entrenamiento: descalcificar la cafetera, cambiar un grifo, instalar un aparato. Las sigues de una en una. Para algo que dura días o semanas, usa Proyectos.',
  get empty() {
    return `Aún no hay nada aquí: pídeselo a ${assistantName()}.`;
  },
  start: 'Empezar paso a paso',
  startShort: 'Empezar',
  resume: 'Reanudar paso a paso',
  resumeShort: 'Reanudar',
  restart: 'Empezar de nuevo',
  stopStepper: 'Detener el paso a paso',
  stepsTitle: 'Pasos',
  timersTitle: 'Temporizadores en curso',
  steps: (n: number) => `${n} ${pluralEs(n, 'paso', 'pasos')}`,
  stepPosition: (n: number, total: number) => `Paso ${n} de ${total}`,
  stepNumber: (n: number) => `Paso ${n}`,
  inProgress: (n: number) => `En curso · paso ${n}`,
  duration: (minutes: number) => durationText(minutes * 60),

  checklist: {
    uncheckAll: 'Desmarcar todo',
    empty: 'Nada que preparar.',
    count: (n: number, total: number) => `${n} de ${total}`,
  },

  scale: {
    label: 'Cantidades para',
    less: 'Una ración menos',
    more: 'Una ración más',
    recipeMakes: (servings: string) => `La receta está escrita para ${servings}.`,
    reset: 'Volver a las cantidades de la receta',
  },

  stepper: {
    previous: 'Anterior',
    next: 'Siguiente',
    finish: 'Terminar',
    get noSteps() {
      return `Aún no hay pasos: pide a ${assistantName()} que los escriba.`;
    },
    progress: 'Progreso',
    close: 'Cerrar',
    done: (kind: StepsKind) => byKind(kind, '¡Buen provecho!', '¡Listo!'),
    goTo: (n: number) => `Ir al paso ${n}`,
  },

  timer: {
    button: (duration: string, label: string) => `${duration} · ${label}`,
    spoken: (label: string, duration: string) => `Iniciar el temporizador ${label}, ${duration}`,
    alreadyRunning: (label: string) => `«${label}» ya está en marcha.`,
    expired: (label: string) => `${label}: ¡es la hora!`,
    stop: 'Detener',
    pause: 'Pausar',
    resume: 'Reanudar',
    addMinute: '+1 min',
    addMinuteSpoken: 'Añadir un minuto',
    cancel: 'Cancelar el temporizador',
    stepLabel: (n: number) => `Paso ${n}`,
  },

  action: {
    more: 'Más',
    addMeal: 'Añadir como comida',
    edit: 'Editar',
    get askAssistant() {
      return `Preguntar a ${assistantName()}`;
    },
    see: 'Ver',
    delete: (kind: StepsKind) => byKind(kind, 'Eliminar la receta', 'Eliminar la guía'),
    deleteConfirm: 'Eliminar',
  },

  delete: {
    title: (kind: StepsKind) => byKind(kind, '¿Eliminar esta receta?', '¿Eliminar esta guía?'),
    message: (_kind: StepsKind) =>
      `Se queda 30 días en la papelera: ${assistantName()} puede recuperarla si se lo pides.`,
  },

  toast: {
    deleted: (kind: StepsKind) => byKind(kind, 'Receta eliminada', 'Guía eliminada'),
    saved: (kind: StepsKind) => byKind(kind, 'Receta guardada', 'Guía guardada'),
    mealAdded: (title: string) => `Añadido al diario de comidas: ${title}`,
    get asked() {
      return `Petición enviada: ${assistantName()} responde en el chat.`;
    },
    undo: 'Deshacer',
  },

  meal: {
    title: 'Añadir como comida',
    portions: 'Raciones comidas',
    portion: (value: string, amount: number) => `${value} ${pluralEs(amount, 'ración', 'raciones')}`,
    makes: (servings: string) => `La receta rinde: ${servings}`,
    when: 'Cuándo',
    date: 'Día',
    time: 'Hora',
    moment: 'Comida',
    get footnote() {
      return `${assistantName()} estima la parte comida a partir de los ingredientes de la receta.`;
    },
    save: 'Añadir',
    less: 'Media ración menos',
    more: 'Media ración más',
  },

  moments: {
    breakfast: 'Desayuno',
    lunch: 'Almuerzo',
    snack: 'Tentempié',
    aperitif: 'Aperitivo',
    dinner: 'Cena',
  },

  edit: {
    title: (kind: StepsKind) => byKind(kind, 'Editar la receta', 'Editar la guía'),
    name: 'Título',
    servings: 'Raciones',
    servingsPlaceholder: '4 personas',
    duration: 'Tiempo total',
    durationNone: 'Sin indicar',
    durationLess: 'Cinco minutos menos',
    durationMore: 'Cinco minutos más',
    description: 'Descripción',
    addIngredient: 'Añadir un ingrediente',
    addStep: 'Añadir un paso',
    ingredient: (n: number) => `Ingrediente ${n}`,
    ingredientName: 'Ingrediente',
    quantity: 'Cantidad',
    group: 'Grupo (opcional)',
    stepTitle: 'Título (opcional)',
    stepText: 'Qué hay que hacer',
    timer: 'Temporizador',
    timerMinutes: 'Minutos',
    timerSeconds: 'Segundos',
    timerLabel: 'Nombre del temporizador',
    moveUp: 'Subir',
    moveDown: 'Bajar',
    remove: 'Quitar',
    currentVersion: 'Versión guardada en otro lugar',
    useCurrent: 'Usar esta versión',
    save: 'Guardar',
    cancel: 'Cancelar',
    error: {
      title: 'Al menos un título.',
      steps: 'Al menos un paso.',
      step: 'Cada paso dice qué hay que hacer.',
      ingredient: 'Cada ingrediente tiene un nombre.',
    },
    discardTitle: '¿Descartar los cambios?',
    discardConfirm: 'Descartar',
    discardKeep: 'Seguir editando',
  },

  ask: {
    subject: '¿Qué quieres hacer?',
    subjectHint: 'Descalcificar la cafetera',
    guidePrompt: (subject: string) => `Escríbeme una guía paso a paso: ${subject}. Guárdala en mis guías.`,
    get title() {
      return `Preguntar a ${assistantName()}`;
    },
    ingredients: 'Ingredientes',
    ingredientPlaceholder: 'Calabacín, feta…',
    add: 'Añadir',
    remove: (name: string) => `Quitar ${name}`,
    options: 'Opciones',
    count: 'Número de recetas',
    fewer: 'Una receta menos',
    more: 'Una receta más',
    maxTime: 'Tiempo máximo',
    servings: 'Personas',
    any: 'Me da igual',
    get message() {
      return `Mensaje a ${assistantName()}`;
    },
    rewrite: 'Reescribir según las opciones',
    get footnote() {
      return `${assistantName()} responde en el chat; las recetas guardadas aparecen aquí.`;
    },
    send: 'Enviar',
    counter: (n: string, limit: string) => `${n} de ${limit}`,
    get disabled() {
      return `No hay ningún chat conectado al servidor: ${assistantName()} no puede responder.`;
    },
    prompt: {
      oneFree: 'Sugiéreme una receta.',
      manyFree: (n: number) => `Sugiéreme ${n} recetas.`,
      one: (list: string) => `Sugiéreme una receta con ${list}.`,
      many: (n: number, list: string) => `Sugiéreme ${n} recetas con ${list}.`,
      time: (minutes: number) => `${minutes} minutos como máximo.`,
      servings: (n: number) => `Para ${n} personas.`,
      saveOne: 'Guárdala en mis recetas.',
      saveMany: 'Guárdalas en mis recetas.',
      and: ' y ',
    },
  },

  assistant: {
    get runningGuide() {
      return `${assistantName()} está escribiendo tu guía…`;
    },
    doneGuide: 'Tu guía está lista.',
    get running() {
      return `${assistantName()} está buscando recetas…`;
    },
    done: (n: number) => `${n} ${pluralEs(n, 'receta nueva', 'recetas nuevas')} de ${assistantName()}`,
    get doneNone() {
      return `${assistantName()} respondió en el chat.`;
    },
    get failed() {
      return `${assistantName()} no pudo responder: mira el chat.`;
    },
    dismiss: 'Cerrar',
  },
};

const zh: typeof fr = {
  recipes: '食谱',
  guides: '指南',
  listTitle: (kind: StepsKind) => byKind(kind, '食谱', '指南'),
  kicker: (kind: StepsKind) => byKind(kind, '食谱', '指南'),
  checklistTitle: (kind: StepsKind) => byKind(kind, '食材', '用具'),

  guideIntro: '食谱和训练以外的分步说明：给咖啡机除垢、更换水龙头、设置设备。你可以一步一步照着做。如果是持续数天或数周的事情，请使用“项目”。',
  get empty() {
    return `这里还没有内容：去问问${assistantName()}吧。`;
  },
  start: '开始分步进行',
  startShort: '开始',
  resume: '继续分步进行',
  resumeShort: '继续',
  restart: '从头开始',
  stopStepper: '停止分步模式',
  stepsTitle: '步骤',
  timersTitle: '进行中的计时器',
  steps: (n: number) => `${n} 个步骤`,
  stepPosition: (n: number, total: number) => `第 ${n} 步，共 ${total} 步`,
  stepNumber: (n: number) => `第 ${n} 步`,
  inProgress: (n: number) => `进行中 · 第 ${n} 步`,
  duration: (minutes: number) => durationText(minutes * 60),

  checklist: {
    uncheckAll: '全部取消勾选',
    empty: '无需准备。',
    count: (n: number, total: number) => `${n}/${total}`,
  },

  scale: {
    label: '份数',
    less: '少一份',
    more: '多一份',
    recipeMakes: (servings: string) => `食谱原本按 ${servings}编写。`,
    reset: '恢复食谱原用量',
  },

  stepper: {
    previous: '上一步',
    next: '下一步',
    finish: '完成',
    get noSteps() {
      return `还没有步骤：请${assistantName()}把它们写出来。`;
    },
    progress: '进度',
    close: '关闭',
    done: (kind: StepsKind) => byKind(kind, '请慢用！', '完成了！'),
    goTo: (n: number) => `前往第 ${n} 步`,
  },

  timer: {
    button: (duration: string, label: string) => `${duration} · ${label}`,
    spoken: (label: string, duration: string) => `启动计时器 ${label}，${duration}`,
    alreadyRunning: (label: string) => `“${label}”已在运行。`,
    expired: (label: string) => `${label}：时间到了！`,
    stop: '停止',
    pause: '暂停',
    resume: '继续',
    addMinute: '+1 分钟',
    addMinuteSpoken: '加一分钟',
    cancel: '取消计时器',
    stepLabel: (n: number) => `第 ${n} 步`,
  },

  action: {
    more: '更多',
    addMeal: '添加为一餐',
    edit: '编辑',
    get askAssistant() {
      return `问${assistantName()}`;
    },
    see: '查看',
    delete: (kind: StepsKind) => byKind(kind, '删除食谱', '删除指南'),
    deleteConfirm: '删除',
  },

  delete: {
    title: (kind: StepsKind) => byKind(kind, '删除这个食谱？', '删除这个指南？'),
    message: (_kind: StepsKind) => `它会在回收站保留 30 天：你开口的话，${assistantName()}可以把它恢复。`,
  },

  toast: {
    deleted: (kind: StepsKind) => byKind(kind, '食谱已删除', '指南已删除'),
    saved: (kind: StepsKind) => byKind(kind, '食谱已保存', '指南已保存'),
    mealAdded: (title: string) => `已添加到饮食日志：${title}`,
    get asked() {
      return `请求已发送：${assistantName()}会在聊天中回复。`;
    },
    undo: '撤销',
  },

  meal: {
    title: '添加为一餐',
    portions: '吃了几份',
    portion: (value: string, _amount: number) => `${value} 份`,
    makes: (servings: string) => `食谱份量：${servings}`,
    when: '时间',
    date: '日期',
    time: '时刻',
    moment: '餐次',
    get footnote() {
      return `${assistantName()}会根据食谱的食材估算你吃了多少。`;
    },
    save: '添加',
    less: '少半份',
    more: '多半份',
  },

  moments: {
    breakfast: '早餐',
    lunch: '午餐',
    snack: '加餐',
    aperitif: '开胃小食',
    dinner: '晚餐',
  },

  edit: {
    title: (kind: StepsKind) => byKind(kind, '编辑食谱', '编辑指南'),
    name: '标题',
    servings: '份数',
    servingsPlaceholder: '4 人份',
    duration: '总时长',
    durationNone: '未设置',
    durationLess: '减少五分钟',
    durationMore: '增加五分钟',
    description: '描述',
    addIngredient: '添加食材',
    addStep: '添加步骤',
    ingredient: (n: number) => `食材 ${n}`,
    ingredientName: '食材',
    quantity: '用量',
    group: '分组（可选）',
    stepTitle: '标题（可选）',
    stepText: '要做什么',
    timer: '计时器',
    timerMinutes: '分钟',
    timerSeconds: '秒',
    timerLabel: '计时器名称',
    moveUp: '上移',
    moveDown: '下移',
    remove: '移除',
    currentVersion: '在别处保存的版本',
    useCurrent: '使用这个版本',
    save: '保存',
    cancel: '取消',
    error: {
      title: '至少需要一个标题。',
      steps: '至少需要一个步骤。',
      step: '每个步骤都要写明做什么。',
      ingredient: '每种食材都要有名称。',
    },
    discardTitle: '放弃修改？',
    discardConfirm: '放弃',
    discardKeep: '继续编辑',
  },

  ask: {
    subject: '你想做什么？',
    subjectHint: '给咖啡机除垢',
    guidePrompt: (subject: string) => `给我写一份分步指南：${subject}。把它保存到我的指南里。`,
    get title() {
      return `问${assistantName()}`;
    },
    ingredients: '食材',
    ingredientPlaceholder: '西葫芦、菲达奶酪…',
    add: '添加',
    remove: (name: string) => `移除 ${name}`,
    options: '选项',
    count: '食谱数量',
    fewer: '少一个食谱',
    more: '多一个食谱',
    maxTime: '最长时间',
    servings: '人数',
    any: '不限',
    get message() {
      return `给${assistantName()}的消息`;
    },
    rewrite: '根据选项重写',
    get footnote() {
      return `${assistantName()}会在聊天中回复；保存的食谱会显示在这里。`;
    },
    send: '发送',
    counter: (n: string, limit: string) => `${n}/${limit}`,
    get disabled() {
      return `服务器上没有连接聊天：${assistantName()}无法回复。`;
    },
    prompt: {
      oneFree: '给我推荐一个食谱。',
      manyFree: (n: number) => `给我推荐 ${n} 个食谱。`,
      one: (list: string) => `给我推荐一个食谱，食材：${list}。`,
      many: (n: number, list: string) => `给我推荐 ${n} 个食谱，食材：${list}。`,
      time: (minutes: number) => `最多 ${minutes} 分钟。`,
      servings: (n: number) => `${n} 人份。`,
      saveOne: '把它保存到我的食谱里。',
      saveMany: '把它们保存到我的食谱里。',
      and: '和',
    },
  },

  assistant: {
    get runningGuide() {
      return `${assistantName()}正在编写你的指南…`;
    },
    doneGuide: '你的指南已准备好。',
    get running() {
      return `${assistantName()}正在找食谱…`;
    },
    done: (n: number) => `${assistantName()}的 ${n} 个新食谱`,
    get doneNone() {
      return `${assistantName()}已在聊天中回复。`;
    },
    get failed() {
      return `${assistantName()}无法回复：请查看聊天。`;
    },
    dismiss: '关闭',
  },
};

export const recipesCopy = localized({ fr, en, es, zh });
