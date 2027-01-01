/** The words of Payments: its settings screen and the approval card of one purchase. */

import { assistantName } from '../../shared/assistant';
import { localized } from '../../shared/i18n';

const fr = {
  title: 'Paiements',
  get footer() {
    return `La carte avec laquelle ${assistantName()} peut payer chez un marchand, après ton accord pour chaque achat.`;
  },
  get intro() {
    return `${assistantName()} prépare l’achat, tu l’approuves ici, dans la discussion, sur une carte qui montre le montant, la boutique et la carte utilisée, en tapant ton code de validation et le cryptogramme. Le numéro n’est jamais montré à l’assistant et aucun des deux codes n’est enregistré.`;
  },
  limit:
    'Seul le prix affiché sur la page est contrôlé\u202f: un site peut quand même débiter un autre montant. Utilise une carte virtuelle plafonnée, pour que ta banque bloque tout dépassement.',
  off: 'Les paiements ne sont pas activés sur ce serveur.',
  card: 'Carte enregistrée',
  none: 'Aucune carte enregistrée.',
  reenter:
    'La carte enregistrée auparavant a été supprimée\u202f: sa clé était rangée à côté d’elle sur le serveur. Saisis-la de nouveau, elle sera chiffrée avec la clé du serveur (PAYMENTS_KEY).',
  saved: (label: string, last4: string, expires: string) => `${label ? `${label} · ` : ''}•••• ${last4} · expire ${expires}`,
  remove: 'Supprimer la carte',
  removed: 'Carte supprimée.',
  add: 'Enregistrer une carte',
  replace: 'Remplacer la carte',
  label: 'Nom de la carte (facultatif)',
  number: 'Numéro de carte',
  expiry: 'Expiration (MM/AA)',
  holder: 'Nom sur la carte',
  save: 'Enregistrer',
  savedNow: 'Carte enregistrée.',
  cardFooter: 'Chiffrée sur ton serveur. Le cryptogramme n’est pas demandé ici\u202f: tu le tapes à chaque achat, avec ton code de validation.',
  wrong: {
    number: 'Ce numéro de carte n’est pas valide.',
    expiry: 'Cette date n’est pas valide, ou la carte a expiré.',
    other: 'Cette carte n’a pas pu être enregistrée. Vérifie ses champs.',
  },
  pay: {
    title: 'Paiement à approuver',
    amount: 'Montant',
    shop: 'Boutique',
    card: 'Carte',
    destinations: 'Données de carte envoyées à',
    alsoShows: (amount: string) => `La page affiche aussi un montant plus élevé\u202f: ${amount}.`,
    field: 'Cryptogramme de la carte',
    hint: 'Les 3 ou 4 chiffres au dos de la carte. Il n’est jamais enregistré.',
    sending: 'Saisie de la carte chez le marchand…',
    wrong: 'Le cryptogramme fait 3 ou 4 chiffres.',
  },
};

const en: typeof fr = {
  title: 'Payments',
  get footer() {
    return `The card ${assistantName()} may pay with on a shop’s site, after your approval of each purchase.`;
  },
  get intro() {
    return `${assistantName()} prepares the purchase, you approve it here, in the chat, on a card showing the amount, the shop and the card used, by typing your validation code and the card’s security code. The number is never shown to the assistant and neither code is saved.`;
  },
  limit:
    'Only the price shown on the page is checked: a site can still charge another amount. Use a virtual card with a spending limit, so your bank blocks anything above it.',
  off: 'Payments are not turned on on this server.',
  card: 'Saved card',
  none: 'No card saved.',
  reenter:
    'The card saved before was deleted: its key was kept beside it on the server. Type it again, it will be encrypted with the server’s key (PAYMENTS_KEY).',
  saved: (label: string, last4: string, expires: string) => `${label ? `${label} · ` : ''}•••• ${last4} · expires ${expires}`,
  remove: 'Delete the card',
  removed: 'Card deleted.',
  add: 'Save a card',
  replace: 'Replace the card',
  label: 'Card name (optional)',
  number: 'Card number',
  expiry: 'Expiry (MM/YY)',
  holder: 'Name on the card',
  save: 'Save',
  savedNow: 'Card saved.',
  cardFooter: 'Encrypted on your server. The security code is not asked here: you type it for each purchase, with your validation code.',
  wrong: {
    number: 'This card number is not valid.',
    expiry: 'This date is not valid, or the card has expired.',
    other: 'This card could not be saved. Check its fields.',
  },
  pay: {
    title: 'Payment to approve',
    amount: 'Amount',
    shop: 'Shop',
    card: 'Card',
    destinations: 'Card details sent to',
    alsoShows: (amount: string) => `The page also shows a higher amount: ${amount}.`,
    field: 'Card security code',
    hint: 'The 3 or 4 digits on the back of the card. It is never saved.',
    sending: 'Entering the card at the shop…',
    wrong: 'The security code is 3 or 4 digits.',
  },
};

const es: typeof fr = {
  title: 'Pagos',
  get footer() {
    return `La tarjeta con la que ${assistantName()} puede pagar en una tienda, tras tu aprobación de cada compra.`;
  },
  get intro() {
    return `${assistantName()} prepara la compra, tú la apruebas aquí, en el chat, en una tarjeta que muestra el importe, la tienda y la tarjeta usada, escribiendo tu código de validación y el código de seguridad de la tarjeta. El número nunca se muestra al asistente y ninguno de los dos códigos se guarda.`;
  },
  limit:
    'Solo se comprueba el precio que muestra la página: un sitio puede cobrar otro importe. Usa una tarjeta virtual con límite, para que tu banco bloquee cualquier exceso.',
  off: 'Los pagos no están activados en este servidor.',
  card: 'Tarjeta guardada',
  none: 'Ninguna tarjeta guardada.',
  reenter:
    'La tarjeta guardada antes se ha eliminado: su clave estaba junto a ella en el servidor. Escríbela de nuevo, se cifrará con la clave del servidor (PAYMENTS_KEY).',
  saved: (label: string, last4: string, expires: string) => `${label ? `${label} · ` : ''}•••• ${last4} · caduca ${expires}`,
  remove: 'Eliminar la tarjeta',
  removed: 'Tarjeta eliminada.',
  add: 'Guardar una tarjeta',
  replace: 'Reemplazar la tarjeta',
  label: 'Nombre de la tarjeta (opcional)',
  number: 'Número de tarjeta',
  expiry: 'Caducidad (MM/AA)',
  holder: 'Nombre en la tarjeta',
  save: 'Guardar',
  savedNow: 'Tarjeta guardada.',
  cardFooter: 'Cifrada en tu servidor. El código de seguridad no se pide aquí: lo escribes en cada compra, con tu código de validación.',
  wrong: {
    number: 'Este número de tarjeta no es válido.',
    expiry: 'Esta fecha no es válida, o la tarjeta ha caducado.',
    other: 'No se pudo guardar esta tarjeta. Revisa sus campos.',
  },
  pay: {
    title: 'Pago por aprobar',
    amount: 'Importe',
    shop: 'Tienda',
    card: 'Tarjeta',
    destinations: 'Datos de la tarjeta enviados a',
    alsoShows: (amount: string) => `La página también muestra un importe mayor: ${amount}.`,
    field: 'Código de seguridad de la tarjeta',
    hint: 'Las 3 o 4 cifras del reverso de la tarjeta. Nunca se guarda.',
    sending: 'Introduciendo la tarjeta en la tienda…',
    wrong: 'El código de seguridad tiene 3 o 4 cifras.',
  },
};

const zh: typeof fr = {
  title: '支付',
  get footer() {
    return `${assistantName()} 在商家网站付款时可用的卡，每笔购买都需你批准。`;
  },
  get intro() {
    return `${assistantName()} 准备好订单，你在这里的聊天中，在一张显示金额、商家和所用卡的卡片上输入你的验证码和卡的安全码来批准。卡号绝不会展示给助手，两个码都绝不会被保存。`;
  },
  limit: '只核对页面上显示的价格：网站仍可能扣取其他金额。请使用有限额的虚拟卡，让银行拦下任何超额扣款。',
  off: '此服务器未开启支付。',
  card: '已保存的卡',
  none: '尚未保存卡。',
  reenter: '之前保存的卡已被删除：它的密钥曾与它一起存放在服务器上。请重新输入，它将用服务器的密钥（PAYMENTS_KEY）加密。',
  saved: (label: string, last4: string, expires: string) => `${label ? `${label} · ` : ''}•••• ${last4} · 有效期至 ${expires}`,
  remove: '删除此卡',
  removed: '卡已删除。',
  add: '保存一张卡',
  replace: '更换此卡',
  label: '卡的名称（可选）',
  number: '卡号',
  expiry: '有效期（月/年）',
  holder: '持卡人姓名',
  save: '保存',
  savedNow: '卡已保存。',
  cardFooter: '在你的服务器上加密保存。这里不需要安全码：每次购买时与你的验证码一起输入。',
  wrong: {
    number: '此卡号无效。',
    expiry: '此日期无效，或卡已过期。',
    other: '无法保存此卡，请检查各栏。',
  },
  pay: {
    title: '待批准的付款',
    amount: '金额',
    shop: '商家',
    card: '卡',
    destinations: '卡信息发送至',
    alsoShows: (amount: string) => `页面上还显示了更高的金额：${amount}。`,
    field: '卡的安全码',
    hint: '卡背面的 3 或 4 位数字，绝不会被保存。',
    sending: '正在商家页面填写卡信息…',
    wrong: '安全码为 3 或 4 位数字。',
  },
};

export const paymentsCopy = localized({ fr, en, es, zh });
