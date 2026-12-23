/**
 * Draws the map on a 2D canvas (DESIGN §7.12.4, §7.12.5): group halos, link and proche
 * hairlines, nodes sized by weight and fogged by depth, the selection ring, and the labels
 * of the three tiers placed greedily without overlap. A canvas 2D context draws a thousand
 * nodes and a few thousand hairlines well inside a frame, and keeps the bundle small; the map
 * only draws when the camera, the selection or a filter changes.
 */

import type { LinkMode, MapTheme } from './colors';
import { tierOf, type Projector } from './camera';
import { hasMedia, type KnowledgeGraph } from './model';

export interface Scene {
  graph: KnowledgeGraph;
  colors: string[];
  /** 1 when the node passes the filters and the search, 0 for a ghost. */
  visible: Uint8Array;
  selected: number;
  hovered: number;
  /** The neighbour `]` / `[` moved to. */
  focused: number;
  linkMode: LinkMode;
  theme: MapTheme;
  /** The search hits, best first, or null without a search. */
  hits: number[] | null;
}

export interface LabelBox {
  x: number;
  y: number;
  w: number;
  h: number;
  text: string;
  /** The node it names, or -1 for a group label. */
  node: number;
  group: string | null;
  count: number;
  alpha: number;
}

export interface Frame {
  xs: Float32Array;
  ys: Float32Array;
  rs: Float32Array;
  depths: Float32Array;
  alphas: Float32Array;
  labels: LabelBox[];
}

export const MAX_LABELS = 40;
const LABEL_CHARS = 28;
const LABEL_HEIGHT = 18;
const LABEL_FONT = '11px system-ui, -apple-system, "Segoe UI", sans-serif';
const GROUP_FONT = '600 11px system-ui, -apple-system, "Segoe UI", sans-serif';
const GHOST = 0.1;
const DIMMED = 0.3;

export function newFrame(count: number): Frame {
  return {
    xs: new Float32Array(count),
    ys: new Float32Array(count),
    rs: new Float32Array(count),
    depths: new Float32Array(count),
    alphas: new Float32Array(count),
    labels: [],
  };
}

/** Opacity 100% at the front of the map to 28% at the back (60% with high contrast). */
export function fogAlpha(depth: number, projector: Projector, highContrast: boolean): number {
  const { distance, mapRadius } = projector.pose;
  const t = Math.min(Math.max((depth - (distance - mapRadius)) / (2 * mapRadius), 0), 1);
  const floor = highContrast ? 0.6 : 0.28;
  return 1 - (1 - floor) * t;
}

export function truncate(text: string, max = LABEL_CHARS): string {
  return text.length > max ? `${text.slice(0, max - 1).trimEnd()}…` : text;
}

/** World radius `0.012 × (1 + 1.6 × weight)`, never under 4 px nor over 22 px on screen. */
export function nodeRadius(weight: number, pixelsPerUnit: number): number {
  return Math.min(Math.max(0.012 * (1 + 1.6 * weight) * pixelsPerUnit, 4), 22);
}

/** The selected (or hovered) node's neighbours, links first. */
function neighbourSet(graph: KnowledgeGraph, index: number, withSimilar: boolean): Set<number> {
  const set = new Set<number>();
  if (index < 0) return set;
  for (const j of graph.outLinks[index]!) set.add(j);
  for (const j of graph.inLinks[index]!) set.add(j);
  if (withSimilar) for (const pair of graph.similar[index]!) set.add(pair.index);
  return set;
}

function onScreen(x: number, y: number, width: number, height: number, margin = 0): boolean {
  return Number.isFinite(x) && x >= -margin && y >= -margin && x <= width + margin && y <= height + margin;
}

/** Projects every node: screen place, radius and fog. */
export function projectScene(scene: Scene, projector: Projector, frame: Frame): void {
  const { graph, theme } = scene;
  const point = { x: 0, y: 0, depth: 0 };
  graph.positions.forEach((p, i) => {
    projector.project(p, point);
    frame.xs[i] = point.x;
    frame.ys[i] = point.y;
    frame.depths[i] = point.depth;
    frame.rs[i] = point.depth > 0 ? nodeRadius(graph.nodes[i]!.weight, projector.pixelsPerUnit(point.depth)) : 0;
    frame.alphas[i] = point.depth > 0 ? fogAlpha(point.depth, projector, theme.highContrast) : 0;
  });
}

type Measure = (text: string, font: string) => number;

const estimate: Measure = (text) => text.length * 6.2;

/**
 * The labels to draw, by priority with collision rejection (DESIGN §7.12.5): the selection,
 * the hovered and focused fiches, the search hits, then the tier's own: group labels far
 * away, groups and the 12 heaviest fiches in view at mid distance, every fiche near the
 * centre close up. At most 40.
 */
export function chooseLabels(scene: Scene, projector: Projector, frame: Frame, measure: Measure = estimate): LabelBox[] {
  const { graph, visible } = scene;
  const { width, height } = projector.viewport;
  const tier = tierOf(projector.pose);
  const placed: LabelBox[] = [];
  const used = new Set<number>();

  const overlaps = (box: { x: number; y: number; w: number; h: number }) =>
    placed.some((o) => box.x < o.x + o.w + 2 && box.x + box.w + 2 > o.x && box.y < o.y + o.h + 2 && box.y + box.h + 2 > o.y);

  const tryNode = (i: number, force = false) => {
    if (placed.length >= MAX_LABELS || i < 0 || used.has(i)) return;
    if (!visible[i] && !force) return;
    const x = frame.xs[i]!;
    const y = frame.ys[i]!;
    if (!onScreen(x, y, width, height, 20)) return;
    const text = truncate(graph.nodes[i]!.title);
    const box = { x: x + frame.rs[i]! + 6, y: y - LABEL_HEIGHT / 2, w: measure(text, LABEL_FONT) + 16, h: LABEL_HEIGHT };
    if (!force && overlaps(box)) return;
    used.add(i);
    placed.push({ ...box, text, node: i, group: null, count: 0, alpha: Math.max(frame.alphas[i]!, 0.55) });
  };

  const groupCounts = new Map<string, number>();
  graph.nodes.forEach((node, i) => {
    if (visible[i] && node.cluster) groupCounts.set(node.cluster, (groupCounts.get(node.cluster) ?? 0) + 1);
  });
  const point = { x: 0, y: 0, depth: 0 };
  const tryGroup = (id: string) => {
    if (placed.length >= MAX_LABELS) return;
    const group = graph.group(id);
    const count = groupCounts.get(id) ?? 0;
    if (!group || count === 0) return;
    const [cx, cy, cz] = group.cluster.centroid;
    projector.project({ x: cx, y: cy, z: cz }, point);
    if (!onScreen(point.x, point.y, width, height)) return;
    const text = group.cluster.label;
    const w = measure(`${text}  ${count}`, GROUP_FONT) + 16;
    const box = { x: point.x - w / 2, y: point.y - LABEL_HEIGHT / 2, w, h: LABEL_HEIGHT };
    if (overlaps(box)) return;
    placed.push({ ...box, text, node: -1, group: id, count, alpha: 1 });
  };

  tryNode(scene.selected, true);
  tryNode(scene.hovered, true);
  tryNode(scene.focused, true);

  if (scene.hits) {
    for (const i of scene.hits) tryNode(i);
    return placed;
  }

  if (tier !== 'far' && scene.selected >= 0) {
    for (const j of neighbourSet(graph, scene.selected, false)) tryNode(j);
  }

  const groupsBySize = graph.groups.map((g) => g.id);
  if (tier === 'far') {
    for (const id of groupsBySize) tryGroup(id);
  } else if (tier === 'mid') {
    for (const id of groupsBySize) tryGroup(id);
    const heavy = graph.nodes
      .map((_, i) => i)
      .filter((i) => visible[i] && onScreen(frame.xs[i]!, frame.ys[i]!, width, height))
      .sort((a, b) => graph.nodes[b]!.weight - graph.nodes[a]!.weight)
      .slice(0, 12);
    for (const i of heavy) tryNode(i);
  } else {
    const cx = width / 2;
    const cy = height / 2;
    const near = graph.nodes
      .map((_, i) => i)
      .filter((i) => visible[i] && onScreen(frame.xs[i]!, frame.ys[i]!, width, height))
      .sort((a, b) => Math.hypot(frame.xs[a]! - cx, frame.ys[a]! - cy) - Math.hypot(frame.xs[b]! - cx, frame.ys[b]! - cy));
    for (const i of near) tryNode(i);
  }
  return placed;
}

/** The node under (x, y): the nearest within its radius plus a margin, ghosts excluded. */
export function hitTest(scene: Scene, frame: Frame, x: number, y: number): { node: number; group: string | null } | null {
  for (let k = frame.labels.length - 1; k >= 0; k -= 1) {
    const label = frame.labels[k]!;
    if (x >= label.x && x <= label.x + label.w && y >= label.y && y <= label.y + label.h) {
      return { node: label.node, group: label.group };
    }
  }
  let best = -1;
  let bestDistance = Infinity;
  for (let i = 0; i < scene.graph.count; i += 1) {
    if (!scene.visible[i] || !(frame.depths[i]! > 0)) continue;
    const d = Math.hypot(frame.xs[i]! - x, frame.ys[i]! - y);
    const reach = Math.max(frame.rs[i]! + 4, 10);
    if (d <= reach && (d < bestDistance - 0.5 || (Math.abs(d - bestDistance) <= 0.5 && frame.depths[i]! < frame.depths[best]!))) {
      best = i;
      bestDistance = d;
    }
  }
  return best === -1 ? null : { node: best, group: null };
}

function roundRect(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number): void {
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

/** Projects, chooses the labels, and draws one frame. `ctx` is already scaled to CSS pixels. */
export function drawScene(ctx: CanvasRenderingContext2D | null, scene: Scene, projector: Projector, frame: Frame): void {
  projectScene(scene, projector, frame);
  const measure: Measure = ctx
    ? (text, font) => {
        ctx.font = font;
        return ctx.measureText(text).width;
      }
    : estimate;
  frame.labels = chooseLabels(scene, projector, frame, measure);
  if (!ctx) return;

  const { graph, theme, visible, colors } = scene;
  const { width, height } = projector.viewport;
  const focus = scene.selected >= 0 ? scene.selected : scene.hovered;
  const lit = neighbourSet(graph, focus, true);
  const dimOthers = scene.selected >= 0;
  const { xs, ys, rs, depths, alphas } = frame;

  ctx.globalAlpha = 1;
  ctx.fillStyle = theme.bg;
  ctx.fillRect(0, 0, width, height);

  // Halos: a soft disc per group at its centroid, behind everything.
  const point = { x: 0, y: 0, depth: 0 };
  for (const group of graph.groups) {
    if (!group.members.some((i) => visible[i])) continue;
    const [cx, cy, cz] = group.cluster.centroid;
    projector.project({ x: cx, y: cy, z: cz }, point);
    if (!(point.depth > 0)) continue;
    const r = group.cluster.radius * projector.pixelsPerUnit(point.depth);
    if (!onScreen(point.x, point.y, width, height, r)) continue;
    ctx.globalAlpha = 1;
    if (theme.highContrast) {
      ctx.strokeStyle = theme.halo;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.arc(point.x, point.y, r, 0, Math.PI * 2);
      ctx.stroke();
    } else {
      const gradient = ctx.createRadialGradient(point.x, point.y, 0, point.x, point.y, r);
      gradient.addColorStop(0, theme.halo);
      gradient.addColorStop(0.7, theme.halo);
      gradient.addColorStop(1, 'rgba(0, 0, 0, 0)');
      ctx.fillStyle = gradient;
      ctx.beginPath();
      ctx.arc(point.x, point.y, r, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  // Edges, bucketed by fog so a few strokes draw them all.
  const TIERS = 6;
  const drawPairs = (pairs: [number, number][], color: string, dash: number[]) => {
    const buckets: [number, number][][] = Array.from({ length: TIERS }, () => []);
    for (const [a, b] of pairs) {
      if (!visible[a] || !visible[b] || !(depths[a]! > 0) || !(depths[b]! > 0)) continue;
      if (focus >= 0 && (a === focus || b === focus)) continue;
      const alpha = (alphas[a]! + alphas[b]!) / 2;
      buckets[Math.min(TIERS - 1, Math.floor(alpha * TIERS))]!.push([a, b]);
    }
    ctx.strokeStyle = color;
    ctx.lineWidth = 1;
    ctx.setLineDash(dash);
    buckets.forEach((bucket, tier) => {
      if (bucket.length === 0) return;
      ctx.globalAlpha = ((tier + 0.5) / TIERS) * (dimOthers ? DIMMED : 1);
      ctx.beginPath();
      for (const [a, b] of bucket) {
        ctx.moveTo(xs[a]!, ys[a]!);
        ctx.lineTo(xs[b]!, ys[b]!);
      }
      ctx.stroke();
    });
    ctx.setLineDash([]);
  };
  drawPairs(graph.linkPairs, theme.edge, []);
  if (scene.linkMode === 'linksAndSimilar') {
    drawPairs(
      graph.similarPairs.map(([a, b]) => [a, b] as [number, number]),
      theme.edgeSimilar,
      [],
    );
  }

  // The selected (or hovered) fiche's links and proches, lit.
  if (focus >= 0 && depths[focus]! > 0) {
    ctx.strokeStyle = theme.tint;
    ctx.lineWidth = 1.5;
    ctx.globalAlpha = 0.7;
    ctx.beginPath();
    for (const j of new Set([...graph.outLinks[focus]!, ...graph.inLinks[focus]!])) {
      if (!(depths[j]! > 0)) continue;
      ctx.moveTo(xs[focus]!, ys[focus]!);
      ctx.lineTo(xs[j]!, ys[j]!);
    }
    ctx.stroke();
    ctx.globalAlpha = 0.5;
    ctx.lineWidth = 1;
    ctx.setLineDash([3, 3]);
    ctx.beginPath();
    for (const pair of graph.similar[focus]!) {
      if (!(depths[pair.index]! > 0)) continue;
      ctx.moveTo(xs[focus]!, ys[focus]!);
      ctx.lineTo(xs[pair.index]!, ys[pair.index]!);
    }
    ctx.stroke();
    ctx.setLineDash([]);
  }

  // Nodes, back to front.
  const order = graph.nodes.map((_, i) => i).filter((i) => depths[i]! > 0);
  order.sort((a, b) => depths[b]! - depths[a]!);
  for (const i of order) {
    const x = xs[i]!;
    const y = ys[i]!;
    const r = rs[i]!;
    if (!onScreen(x, y, width, height, r + 4)) continue;
    let alpha = alphas[i]!;
    if (!visible[i]) alpha = GHOST;
    else if (dimOthers && i !== scene.selected && !lit.has(i)) alpha *= DIMMED;
    else if (lit.has(i) || i === focus) alpha = 1;
    ctx.globalAlpha = alpha;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    if (graph.nodes[i]!.expired) {
      ctx.strokeStyle = colors[i]!;
      ctx.lineWidth = Math.max(1.5, r / 3);
      ctx.stroke();
    } else {
      ctx.fillStyle = colors[i]!;
      ctx.fill();
      if (theme.highContrast) {
        ctx.strokeStyle = theme.label;
        ctx.lineWidth = 1;
        ctx.stroke();
      }
    }
  }

  // A small frame at the corner of a fiche with a picture or a video, over every node.
  for (const i of order) {
    if (!visible[i] || !hasMedia(graph.nodes[i]!)) continue;
    const size = Math.min(Math.max(rs[i]! * 0.9, 6), 12);
    const x = xs[i]! + rs[i]! * 0.7 - size / 2;
    const y = ys[i]! + rs[i]! * 0.7 - size / 2;
    if (!onScreen(x, y, width, height, size)) continue;
    ctx.globalAlpha = dimOthers && i !== scene.selected && !lit.has(i) ? alphas[i]! * DIMMED : 1;
    ctx.fillStyle = theme.bg;
    ctx.strokeStyle = theme.label;
    ctx.lineWidth = 1.25;
    ctx.beginPath();
    roundRect(ctx, x, y, size * 1.25, size, 1.5);
    ctx.fill();
    ctx.stroke();
  }

  const ring = (i: number, color: string, width: number, dash: number[]) => {
    if (i < 0 || !(depths[i]! > 0)) return;
    ctx.globalAlpha = 1;
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.setLineDash(dash);
    ctx.beginPath();
    ctx.arc(xs[i]!, ys[i]!, rs[i]! + 3, 0, Math.PI * 2);
    ctx.stroke();
    ctx.setLineDash([]);
  };
  if (scene.hovered !== scene.selected) ring(scene.hovered, theme.labelSecondary, 1, []);
  ring(scene.focused, theme.tint, 1.5, [2, 2]);
  ring(scene.selected, theme.tint, 2, []);

  // Labels on a capsule, so they stay readable over nodes and lines.
  ctx.textBaseline = 'middle';
  for (const label of frame.labels) {
    ctx.globalAlpha = label.alpha;
    ctx.fillStyle = theme.labelBg;
    ctx.beginPath();
    roundRect(ctx, label.x, label.y, label.w, label.h, label.h / 2);
    ctx.fill();
    const mid = label.y + label.h / 2 + 0.5;
    if (label.group) {
      ctx.font = GROUP_FONT;
      ctx.fillStyle = theme.labelSecondary;
      ctx.fillText(label.text, label.x + 8, mid);
      const textWidth = ctx.measureText(`${label.text}  `).width;
      ctx.fillText(String(label.count), label.x + 8 + textWidth, mid);
    } else {
      ctx.font = LABEL_FONT;
      ctx.fillStyle = label.node === scene.selected ? theme.tint : theme.label;
      ctx.fillText(label.text, label.x + 8, mid);
    }
  }
  ctx.globalAlpha = 1;
}
