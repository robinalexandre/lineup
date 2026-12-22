/** The words of My profile (docs/health-profile.md). */

import { assistantName } from '../../shared/assistant';
import { localized } from '../../shared/i18n';

const NBSP = '\u00a0';
const NNBSP = '\u202f';

const fr = {
  title: 'Mon profil',
  loading: 'Chargement du profil',
  off: 'Ce serveur ne propose pas encore de profil.',
  save: 'Enregistrer',
  saved: 'Enregistré',
  notSaid: 'Non renseigné',
  optional: 'Facultatif',
  about: {
    title: 'Toi',
    footer: 'Tout est facultatif. Vide un champ pour l’effacer.',
    weight: 'Poids',
    measured: 'Mesuré par ta balance connectée ou Apple Santé.',
    height: 'Taille',
    birthYear: 'Année de naissance',
    sex: 'Sexe',
    activity: 'Activité habituelle',
  },
  sex: { female: 'Femme', male: 'Homme' } as Record<string, string>,
  activity: { sedentary: 'Sédentaire', light: 'Légère', moderate: 'Modérée', high: 'Soutenue' } as Record<string, string>,
  goal: {
    title: 'Ton objectif',
    aim: 'Je veux',
    words: 'Avec tes mots',
    wordsHint: 'Par exemple, reprendre la course',
  },
  goals: { lose: 'Perdre du poids', maintain: 'Garder mon poids', gain: 'Prendre du muscle' } as Record<string, string>,
  targets: {
    title: 'Objectifs du jour',
    energy: 'Calories',
    protein: 'Protéines',
    low: (name: string) => `${name}, minimum`,
    high: (name: string) => `${name}, maximum`,
    to: 'à',
    footer: 'Vide les deux champs pour retirer un objectif.',
    server: (name: string, band: string) =>
      `${name}${NNBSP}: ${band}, réglé sur ton serveur. Saisis le tien pour le remplacer.`,
  },
  suggestion: {
    title: 'Suggestion',
    use: 'Utiliser cette suggestion',
    disclaimer: 'C’est une estimation, pas un avis médical.',
    missing: (list: string) => `Pour estimer les calories, il manque${NNBSP}: ${list}.`,
    minor: 'Aucune suggestion avant 18 ans.',
    underweight: `Ton poids est déjà bas pour ta taille${NNBSP}: ces chiffres le maintiennent, sans en perdre.`,
  },
  fields: {
    weight_kg: 'le poids',
    height_cm: 'la taille',
    birth_year: 'l’année de naissance',
    activity: 'l’activité habituelle',
  } as Record<string, string>,
  unasked: {
    get label() {
      return `${assistantName()} peut parler de mon poids sans que je le demande`;
    },
  },
  problem: {
    number: 'Saisis un nombre.',
    both: 'Remplis le minimum et le maximum.',
    weight_kg: `Entre 20 et 400${NBSP}kg.`,
    height_cm: `Entre 90 et 250${NBSP}cm.`,
    birth_year: 'Saisis une année de naissance valide.',
    goal_words: `200${NBSP}caractères au plus.`,
    kcal: `Entre 500 et 10${NNBSP}000${NBSP}kcal, le minimum d’abord.`,
    protein_g: `Entre 10 et 500${NBSP}g, le minimum d’abord.`,
    other: 'Le serveur a refusé cette valeur.',
  } as Record<string, string>,
};

const en: typeof fr = {
  title: 'My profile',
  loading: 'Loading your profile',
  off: 'This server has no profile yet.',
  save: 'Save',
  saved: 'Saved',
  notSaid: 'Not set',
  optional: 'Optional',
  about: {
    title: 'About you',
    footer: 'Everything is optional. Empty a field to erase it.',
    weight: 'Weight',
    measured: 'Measured by your connected scale or Apple Health.',
    height: 'Height',
    birthYear: 'Year of birth',
    sex: 'Sex',
    activity: 'Usual activity',
  },
  sex: { female: 'Female', male: 'Male' },
  activity: { sedentary: 'Sedentary', light: 'Light', moderate: 'Moderate', high: 'High' },
  goal: {
    title: 'Your goal',
    aim: 'I want to',
    words: 'In your words',
    wordsHint: 'For example, get back to running',
  },
  goals: { lose: 'Lose weight', maintain: 'Keep my weight', gain: 'Gain muscle' },
  targets: {
    title: 'Daily targets',
    energy: 'Calories',
    protein: 'Protein',
    low: (name: string) => `${name}, low`,
    high: (name: string) => `${name}, high`,
    to: 'to',
    footer: 'Empty both fields to remove a target.',
    server: (name: string, band: string) => `${name}: ${band}, set on your server. Type your own to replace it.`,
  },
  suggestion: {
    title: 'Suggestion',
    use: 'Use this suggestion',
    disclaimer: 'This is an estimate, not medical advice.',
    missing: (list: string) => `To estimate calories, we still need: ${list}.`,
    minor: 'Nothing is suggested under 18.',
    underweight: 'Your weight is already low for your height: these figures keep it rather than lower it.',
  },
  fields: {
    weight_kg: 'your weight',
    height_cm: 'your height',
    birth_year: 'your year of birth',
    activity: 'your usual activity',
  },
  unasked: {
    get label() {
      return `${assistantName()} may bring up my weight without me asking`;
    },
  },
  problem: {
    number: 'Enter a number.',
    both: 'Fill in both the low and the high figure.',
    weight_kg: `Between 20 and 400${NBSP}kg.`,
    height_cm: `Between 90 and 250${NBSP}cm.`,
    birth_year: 'Enter a valid year of birth.',
    goal_words: '200 characters at most.',
    kcal: `Between 500 and 10,000${NBSP}kcal, low figure first.`,
    protein_g: `Between 10 and 500${NBSP}g, low figure first.`,
    other: 'The server refused this value.',
  },
};

const es: typeof fr = {
  title: 'Mi perfil',
  loading: 'Cargando tu perfil',
  off: 'Este servidor aún no ofrece un perfil.',
  save: 'Guardar',
  saved: 'Guardado',
  notSaid: 'Sin indicar',
  optional: 'Opcional',
  about: {
    title: 'Sobre ti',
    footer: 'Todo es opcional. Vacía un campo para borrarlo.',
    weight: 'Peso',
    measured: 'Medido por tu báscula conectada o Apple Health.',
    height: 'Altura',
    birthYear: 'Año de nacimiento',
    sex: 'Sexo',
    activity: 'Actividad habitual',
  },
  sex: { female: 'Mujer', male: 'Hombre' },
  activity: { sedentary: 'Sedentaria', light: 'Ligera', moderate: 'Moderada', high: 'Intensa' },
  goal: {
    title: 'Tu objetivo',
    aim: 'Quiero',
    words: 'Con tus palabras',
    wordsHint: 'Por ejemplo, volver a correr',
  },
  goals: { lose: 'Perder peso', maintain: 'Mantener mi peso', gain: 'Ganar músculo' },
  targets: {
    title: 'Objetivos diarios',
    energy: 'Calorías',
    protein: 'Proteínas',
    low: (name: string) => `${name}, mínimo`,
    high: (name: string) => `${name}, máximo`,
    to: 'a',
    footer: 'Vacía los dos campos para quitar un objetivo.',
    server: (name: string, band: string) => `${name}: ${band}, fijado en tu servidor. Escribe el tuyo para sustituirlo.`,
  },
  suggestion: {
    title: 'Sugerencia',
    use: 'Usar esta sugerencia',
    disclaimer: 'Es una estimación, no un consejo médico.',
    missing: (list: string) => `Para estimar las calorías falta: ${list}.`,
    minor: 'No se sugiere nada antes de los 18 años.',
    underweight: 'Tu peso ya es bajo para tu altura: estas cifras lo mantienen en lugar de reducirlo.',
  },
  fields: {
    weight_kg: 'el peso',
    height_cm: 'la altura',
    birth_year: 'el año de nacimiento',
    activity: 'la actividad habitual',
  },
  unasked: {
    get label() {
      return `${assistantName()} puede hablar de mi peso sin que yo lo pida`;
    },
  },
  problem: {
    number: 'Escribe un número.',
    both: 'Rellena el mínimo y el máximo.',
    weight_kg: `Entre 20 y 400${NBSP}kg.`,
    height_cm: `Entre 90 y 250${NBSP}cm.`,
    birth_year: 'Escribe un año de nacimiento válido.',
    goal_words: '200 caracteres como máximo.',
    kcal: `Entre 500 y 10.000${NBSP}kcal, primero el mínimo.`,
    protein_g: `Entre 10 y 500${NBSP}g, primero el mínimo.`,
    other: 'El servidor ha rechazado este valor.',
  },
};

const zh: typeof fr = {
  title: '我的资料',
  loading: '正在加载资料',
  off: '此服务器尚不支持个人资料。',
  save: '保存',
  saved: '已保存',
  notSaid: '未填写',
  optional: '选填',
  about: {
    title: '关于你',
    footer: '所有项目均为选填。清空即可删除。',
    weight: '体重',
    measured: '由你的联网体重秤或 Apple Health 测得。',
    height: '身高',
    birthYear: '出生年份',
    sex: '性别',
    activity: '日常活动量',
  },
  sex: { female: '女', male: '男' },
  activity: { sedentary: '久坐', light: '轻度', moderate: '中等', high: '高强度' },
  goal: {
    title: '你的目标',
    aim: '我想',
    words: '用你自己的话',
    wordsHint: '例如：重新开始跑步',
  },
  goals: { lose: '减重', maintain: '保持体重', gain: '增肌' },
  targets: {
    title: '每日目标',
    energy: '热量',
    protein: '蛋白质',
    low: (name: string) => `${name}下限`,
    high: (name: string) => `${name}上限`,
    to: '至',
    footer: '清空两个输入框即可移除该目标。',
    server: (name: string, band: string) => `${name}：${band}，由服务器设置。填写你自己的数值即可替换。`,
  },
  suggestion: {
    title: '建议',
    use: '使用此建议',
    disclaimer: '这只是估算，不是医疗建议。',
    missing: (list: string) => `要估算热量，还需要：${list}。`,
    minor: '未满 18 岁不提供建议。',
    underweight: '相对于身高，你的体重已经偏低：这些数值用于维持体重，而不是减重。',
  },
  fields: {
    weight_kg: '体重',
    height_cm: '身高',
    birth_year: '出生年份',
    activity: '日常活动量',
  },
  unasked: {
    get label() {
      return `${assistantName()}可以主动提起我的体重`;
    },
  },
  problem: {
    number: '请输入数字。',
    both: '请同时填写下限和上限。',
    weight_kg: `应在 20 到 400${NBSP}kg 之间。`,
    height_cm: `应在 90 到 250${NBSP}cm 之间。`,
    birth_year: '请输入有效的出生年份。',
    goal_words: '最多 200 个字符。',
    kcal: `应在 500 到 10,000${NBSP}kcal 之间，下限在前。`,
    protein_g: `应在 10 到 500${NBSP}g 之间，下限在前。`,
    other: '服务器拒绝了该数值。',
  },
};

export const healthCopy = localized({ fr, en, es, zh });
