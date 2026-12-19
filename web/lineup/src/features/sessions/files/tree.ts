/** A flat list of paths as a folder tree, and the folders a file can be added to. */

import type { FileEntry } from '../../../api/sessionFiles';

export interface TreeNode {
  name: string;
  /** The folder's or file's full path. */
  path: string;
  folder: boolean;
  size: number;
  children: TreeNode[];
}

export function buildTree(files: readonly FileEntry[]): TreeNode[] {
  const root: TreeNode = { name: '', path: '', folder: true, size: 0, children: [] };
  for (const file of files) {
    let node = root;
    const parts = file.path.split('/');
    parts.forEach((part, index) => {
      const path = parts.slice(0, index + 1).join('/');
      const last = index === parts.length - 1;
      let child = node.children.find((c) => c.name === part && c.folder === !last);
      if (!child) {
        child = { name: part, path, folder: !last, size: last ? file.size : 0, children: [] };
        node.children.push(child);
      }
      node = child;
    });
  }
  const order = (nodes: TreeNode[]) => {
    nodes.sort((a, b) => Number(b.folder) - Number(a.folder) || a.name.localeCompare(b.name));
    for (const node of nodes) order(node.children);
  };
  order(root.children);
  return root.children;
}

/** Every folder that holds a listed file, shortest first, "" (the top) not included. */
export function foldersOf(files: readonly FileEntry[], limit = 300): string[] {
  const found = new Set<string>();
  for (const file of files) {
    const parts = file.path.split('/').slice(0, -1);
    parts.forEach((_, index) => found.add(parts.slice(0, index + 1).join('/')));
  }
  return [...found].sort((a, b) => a.length - b.length || a.localeCompare(b)).slice(0, limit);
}

const SECRET_NAME = /^(\.env(\..*)?|\.envrc|\.netrc|\.npmrc|\.pypirc|\.git-credentials|\.htpasswd|credentials(\.json)?|id_(rsa|dsa|ed25519|ecdsa)(\.pub)?|.*\.(pem|key|p12|pfx|jks|keystore|ppk|kdbx))$/i;

/** Whether a name can be added: one plain component the hub will not refuse. */
export function validName(name: string): 'ok' | 'bad' | 'secret' {
  if (!name || name.length > 200 || name === '.' || name === '..' || /[/\\]/.test(name) || name !== name.trim()) return 'bad';
  if (/[\u0000-\u001f\u007f]/.test(name)) return 'bad';
  return SECRET_NAME.test(name) ? 'secret' : 'ok';
}
