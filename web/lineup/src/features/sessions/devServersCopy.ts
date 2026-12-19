/**
 * The words of a session's dev servers (docs/hub-api.md §8.15, the native `Sessions.xcstrings`),
 * one table per language.
 */

import { localized } from '../../shared/i18n';

const fr = {
  label: 'Serveurs de dev',
  open: 'Ouvrir',
  stop: 'Arrêter',
  stopping: 'Arrêt en cours…',
  confirmTitle: (port: number) => `Arrêter le serveur du port ${port} ?`,
  confirmMessage: 'Le processus qui écoute sur ce port est arrêté sur l’ordinateur de la session.',
  local: 'Seulement sur cet ordinateur',
  noAddress: 'Aucune adresse définie sur cet ordinateur',
  stopped: 'Arrêt demandé',
  failed: 'Le serveur n’a pas pu être arrêté.',
};

const en: typeof fr = {
  label: 'Dev servers',
  open: 'Open',
  stop: 'Stop',
  stopping: 'Stopping…',
  confirmTitle: (port: number) => `Stop the server on port ${port}?`,
  confirmMessage: 'The process listening on that port is stopped on the session’s computer.',
  local: 'Only on that computer',
  noAddress: 'No address set on that computer',
  stopped: 'Stop requested',
  failed: 'The server could not be stopped.',
};

const es: typeof fr = {
  label: 'Servidores de desarrollo',
  open: 'Abrir',
  stop: 'Detener',
  stopping: 'Deteniendo…',
  confirmTitle: (port: number) => `¿Detener el servidor del puerto ${port}?`,
  confirmMessage: 'El proceso que escucha en ese puerto se detiene en el ordenador de la sesión.',
  local: 'Solo en ese ordenador',
  noAddress: 'Sin dirección en ese ordenador',
  stopped: 'Detención solicitada',
  failed: 'No se pudo detener el servidor.',
};

const zh: typeof fr = {
  label: '开发服务器',
  open: '打开',
  stop: '停止',
  stopping: '正在停止…',
  confirmTitle: (port: number) => `停止端口 ${port} 上的服务器？`,
  confirmMessage: '会话所在电脑上监听该端口的进程将被停止。',
  local: '仅限那台电脑',
  noAddress: '那台电脑未设置地址',
  stopped: '已请求停止',
  failed: '无法停止该服务器。',
};

export const devServersCopy = localized({ fr, en, es, zh });
