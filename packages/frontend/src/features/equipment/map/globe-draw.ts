/**
 * Draws one frame of the globe on a 2D canvas and returns what can be hovered or clicked. Restrained colour: a pale
 * sea, warm-grey land, hairline grid; the heaters carry the colour.
 */
import { BANDS, HAZARD_LABEL, circleRing, formatRadius, type Band, type Glyph, type MapUnit } from './map-model';
import type { FacilityArea, HazardKind, HazardZone } from './map-types';
import { MAX_ZOOM, inArea, project, unproject, visibleBounds, type Size, type State, type View } from './globe-engine';

/** A design token's colour (canvas cannot read CSS variables). */
export function tokenColor(token: string, fallback: string): string {
  if (typeof window === 'undefined') return fallback;
  const v = getComputedStyle(document.documentElement).getPropertyValue(token).trim();
  return v || fallback;
}

export interface Palette {
  page: string;
  sea: string;
  land: string;
  coast: string;
  grid: string;
  border: string;
  stateText: string;
  halo: string;
  text: string;
  muted: string;
  card: string;
  primary: string;
  focusRing: string;
  bands: Record<Band, string>;
  hazards: Record<HazardKind, string>;
  font: string;
}

export function readPalette(): Palette {
  const dark = typeof window !== 'undefined' && document.documentElement.classList.contains('dark');
  return {
    page: tokenColor('--color-background', '#f8fafc'),
    sea: dark ? '#1b2533' : '#e6edf3',
    land: dark ? '#2b3442' : '#f6f4ef',
    coast: dark ? '#465266' : '#c9ced6',
    grid: dark ? 'rgba(148,163,184,0.16)' : 'rgba(100,116,139,0.14)',
    border: dark ? 'rgba(148,163,184,0.55)' : 'rgba(71,85,105,0.5)',
    stateText: dark ? 'rgba(203,213,225,0.75)' : 'rgba(71,85,105,0.8)',
    halo: dark ? 'rgba(15,23,42,0.85)' : 'rgba(255,255,255,0.9)',
    text: tokenColor('--color-foreground', '#0f172a'),
    muted: tokenColor('--color-muted-foreground', '#475569'),
    card: tokenColor('--color-card', '#ffffff'),
    primary: tokenColor('--color-primary', '#005096'),
    focusRing: 'rgba(0,80,150,0.25)',
    bands: {
      low: tokenColor(BANDS.low.token, '#dc2626'),
      part: tokenColor(BANDS.part.token, '#f59e0b'),
      done: tokenColor(BANDS.done.token, '#16a34a'),
    },
    hazards: {
      H2S: tokenColor('--color-danger-solid', '#dc2626'),
      HIGH_PRESSURE: tokenColor('--color-warning-solid', '#f59e0b'),
      HOT_WORK: '#ea580c',
    },
    font: typeof window === 'undefined' ? 'sans-serif' : getComputedStyle(document.body).fontFamily || 'sans-serif',
  };
}

export type Target = { kind: 'unit'; id: number; x: number; y: number; r: number } | { kind: 'cluster'; ids: number[]; x: number; y: number; r: number };

export interface Scene {
  units: readonly MapUnit[];
  heat: readonly MapUnit[];
  facilities: readonly FacilityArea[];
  hazards: readonly HazardZone[];
  me: { at: [number, number]; accuracyM: number } | null;
  land: readonly [number, number][][];
  states: readonly State[];
  hotId: number | null;
  selectedId: number | null;
  /** The small still maps: no clusters, no labels except the selected pin. */
  compact?: boolean;
}

/* ---- shapes (the same drawings as the DOM pins in map-pins.ts) ------------------------------------------------ */

const PIN_BODY = new Path2D('M15 37C15 37 2 23.6 2 14.5a13 13 0 0 1 26 0C28 23.6 15 37 15 37Z');
const GLYPHS: Record<Glyph, { fill?: Path2D; stroke?: Path2D }> = {
  heater: {
    fill: new Path2D('M12 3c.6 2.6 3.8 4.3 3.8 8.3A3.8 3.8 0 0 1 8.2 11.6c0-1.3.6-2.3 1.5-3 .2 1.2.9 2 1.8 2.3C11 8 11.4 5.2 12 3Z'),
    stroke: new Path2D('M7 15.5a5 5 0 0 0 10 0'),
  },
  vessel: { stroke: new Path2D('M12 3.5a4 4 0 0 1 4 4v9a4 4 0 0 1-4 4a4 4 0 0 1-4-4v-9a4 4 0 0 1 4-4Z M8 12h8') },
  reboiler: { stroke: new Path2D('M8 7.5h8a4.5 4.5 0 0 1 0 9H8a4.5 4.5 0 0 1 0-9Z M7 12c1.2-1.4 2.4-1.4 3.6 0s2.4 1.4 3.6 0 2.4-1.4 3 0') },
};
const MARKS: Record<Band, { fill?: Path2D; stroke?: Path2D }> = {
  low: { stroke: new Path2D('M8 4.2v4.6'), fill: new Path2D('M9.2 11.6a1.2 1.2 0 1 1-2.4 0a1.2 1.2 0 1 1 2.4 0Z') },
  part: { fill: new Path2D('M8 3.5a4.5 4.5 0 0 1 0 9Z'), stroke: new Path2D('M12.5 8a4.5 4.5 0 1 1-9 0a4.5 4.5 0 1 1 9 0Z') },
  done: { stroke: new Path2D('M4.6 8.3l2.2 2.2 4.6-4.8') },
};

function drawPin(ctx: CanvasRenderingContext2D, p: Palette, x: number, y: number, band: Band, glyph: Glyph, scale: number, ring: boolean) {
  ctx.save();
  ctx.translate(x, y);
  ctx.scale(scale, scale);
  ctx.translate(-15, -37);
  if (ring) {
    ctx.beginPath();
    ctx.arc(15, 14.5, 17.5, 0, Math.PI * 2);
    ctx.strokeStyle = p.focusRing;
    ctx.lineWidth = 6;
    ctx.stroke();
    ctx.strokeStyle = p.primary;
    ctx.lineWidth = 2;
    ctx.stroke();
  }
  ctx.shadowColor = 'rgba(15,23,42,0.35)';
  ctx.shadowBlur = 3;
  ctx.shadowOffsetY = 1;
  ctx.fillStyle = p.bands[band];
  ctx.fill(PIN_BODY);
  ctx.shadowColor = 'transparent';
  ctx.strokeStyle = '#ffffff';
  ctx.lineWidth = 2;
  ctx.stroke(PIN_BODY);
  // the class glyph, 14 px, centred in the head
  ctx.save();
  ctx.translate(8, 7.5);
  ctx.scale(14 / 24, 14 / 24);
  const g = GLYPHS[glyph];
  ctx.fillStyle = '#ffffff';
  ctx.strokeStyle = '#ffffff';
  ctx.lineWidth = 2.2;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (g.fill) ctx.fill(g.fill);
  if (g.stroke) ctx.stroke(g.stroke);
  ctx.restore();
  // the band's corner mark, so colour is never the only signal
  ctx.save();
  ctx.translate(22.5, 1);
  ctx.beginPath();
  ctx.arc(4.5, 4.5, 7.5, 0, Math.PI * 2);
  ctx.fillStyle = '#ffffff';
  ctx.fill();
  ctx.strokeStyle = 'rgba(15,23,42,0.12)';
  ctx.lineWidth = 1;
  ctx.stroke();
  ctx.translate(-3.5, -3.5);
  const m = MARKS[band];
  const markColor = band === 'part' ? tokenColor('--color-warning-text', '#92400e') : p.bands[band];
  ctx.fillStyle = markColor;
  ctx.strokeStyle = markColor;
  ctx.lineWidth = band === 'part' ? 1.5 : 2;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (m.fill) ctx.fill(m.fill);
  if (m.stroke) ctx.stroke(m.stroke);
  ctx.restore();
  ctx.restore();
}

function drawCluster(ctx: CanvasRenderingContext2D, p: Palette, x: number, y: number, counts: Record<Band, number>, hot: boolean): number {
  const total = counts.low + counts.part + counts.done;
  const size = total >= 25 ? 52 : total >= 10 ? 44 : 38;
  const outer = size / 2;
  const r = outer - 4;
  ctx.save();
  ctx.translate(x, y);
  if (hot) ctx.scale(1.08, 1.08);
  ctx.shadowColor = 'rgba(15,23,42,0.25)';
  ctx.shadowBlur = 4;
  ctx.shadowOffsetY = 1;
  ctx.beginPath();
  ctx.arc(0, 0, outer - 1, 0, Math.PI * 2);
  ctx.fillStyle = '#ffffff';
  ctx.fill();
  ctx.shadowColor = 'transparent';
  let a = -Math.PI / 2;
  for (const b of ['low', 'part', 'done'] as const) {
    if (!counts[b]) continue;
    const sweep = (counts[b] / total) * Math.PI * 2;
    ctx.beginPath();
    ctx.arc(0, 0, r, a, a + sweep);
    ctx.strokeStyle = p.bands[b];
    ctx.lineWidth = 5;
    ctx.stroke();
    a += sweep;
  }
  ctx.fillStyle = '#0f172a';
  ctx.font = `600 13px ${p.font}`;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(String(total), 0, 0.5);
  ctx.restore();
  return outer;
}

/* ---- lines and areas on the sphere ---------------------------------------------------------------------------- */

/** A ring on the sphere as a canvas path; points round the back are pushed to the rim, so fills stay closed. */
function ringPath(ctx: CanvasRenderingContext2D, v: View, s: Size, ring: readonly [number, number][]): boolean {
  let any = false;
  ctx.beginPath();
  ring.forEach(([lon, lat], i) => {
    const [px, py, f] = project(v, s, lon, lat);
    let x = px;
    let y = py;
    if (f >= 0) any = true;
    else {
      const dx = x - s.w / 2;
      const dy = y - s.h / 2;
      const k = v.r / (Math.hypot(dx, dy) || 1);
      x = s.w / 2 + dx * k;
      y = s.h / 2 + dy * k;
    }
    if (i === 0) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  });
  ctx.closePath();
  return any;
}

/** A line on the sphere, drawn only where it faces the viewer. */
function strokeLine(ctx: CanvasRenderingContext2D, v: View, s: Size, pts: readonly [number, number][]) {
  ctx.beginPath();
  let pen = false;
  for (const [lon, lat] of pts) {
    const [x, y, f] = project(v, s, lon, lat);
    if (f < 0) {
      pen = false;
      continue;
    }
    if (pen) ctx.lineTo(x, y);
    else ctx.moveTo(x, y);
    pen = true;
  }
  ctx.stroke();
}

/** Like strokeLine, but drops points less than a pixel apart: the state borders have many points. */
function strokeBorder(ctx: CanvasRenderingContext2D, v: View, s: Size, pts: readonly [number, number][]) {
  let pen = false;
  let lx = 0;
  let ly = 0;
  for (const [lon, lat] of pts) {
    const [x, y, f] = project(v, s, lon, lat);
    if (f < 0) {
      pen = false;
      continue;
    }
    if (!pen) {
      ctx.moveTo(x, y);
      pen = true;
    } else if (Math.abs(x - lx) + Math.abs(y - ly) >= 0.9) ctx.lineTo(x, y);
    else continue;
    lx = x;
    ly = y;
  }
}

const overlaps = (a: [number, number, number, number], b: [number, number, number, number]) => a[0] <= b[2] && a[2] >= b[0] && a[1] <= b[3] && a[3] >= b[1];

function drawStates(ctx: CanvasRenderingContext2D, v: View, s: Size, p: Palette, states: readonly State[], zoom: number) {
  if (states.length === 0 || zoom < 2.6) return;
  const view = visibleBounds(v, s);
  const shown = states.filter((st) => overlaps(st.box, view));
  ctx.beginPath();
  for (const st of shown) for (const r of st.rings) strokeBorder(ctx, v, s, r);
  ctx.strokeStyle = p.border;
  ctx.lineWidth = zoom < 5 ? 0.7 : zoom < 9 ? 1 : 1.4;
  ctx.setLineDash(zoom >= 9 ? [6, 4] : []);
  ctx.stroke();
  ctx.setLineDash([]);

  // Names: at country scale on each state's centre when it is big enough; zoomed in, the states either side of the view.
  const taken: [number, number, number, number][] = [];
  const label = (name: string, x: number, y: number, size: number) => {
    ctx.font = `500 ${size}px ${p.font}`;
    const w = ctx.measureText(name).width;
    const box: [number, number, number, number] = [x - w / 2 - 4, y - size, x + w / 2 + 4, y + size];
    if (taken.some((t) => overlaps(t, box))) return;
    taken.push(box);
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.lineWidth = 3;
    ctx.strokeStyle = p.halo;
    ctx.strokeText(name, x, y);
    ctx.fillStyle = p.stateText;
    ctx.fillText(name, x, y);
  };
  const D = Math.PI / 180;
  if (zoom < 8.5) {
    if (zoom < 3.6) return;
    const bySize = [...shown].sort((a, b) => b.box[2] - b.box[0] - (a.box[2] - a.box[0]));
    for (const st of bySize) {
      if ((st.box[2] - st.box[0]) * D * v.r < 70) continue;
      const [x, y, f] = project(v, s, st.labelAt[0], st.labelAt[1]);
      if (f > 0.1) label(st.name, x, y, zoom < 5 ? 11 : 13);
    }
    return;
  }
  // Zoomed in: look at a few points across the screen and name the state under each, once.
  const named = new Set<string>();
  for (const fy of [0.12, 0.88, 0.5]) {
    for (const fx of [0.18, 0.82, 0.5]) {
      const geo = unproject(v, s, fx * s.w, fy * s.h);
      if (!geo) continue;
      const st = shown.find((x) => !named.has(x.name) && geo[0] >= x.box[0] && geo[0] <= x.box[2] && geo[1] >= x.box[1] && geo[1] <= x.box[3] && inArea(geo, x.rings));
      if (!st) continue;
      named.add(st.name);
      label(st.name, fx * s.w, fy * s.h, 13);
    }
  }
}

const GRID_STEPS = [30, 10, 5, 2, 1, 0.5, 0.2, 0.1, 0.05, 0.02, 0.01];

function drawGraticule(ctx: CanvasRenderingContext2D, v: View, s: Size, p: Palette) {
  const step = GRID_STEPS.find((g) => g * (Math.PI / 180) * v.r <= 160) ?? 0.01;
  const [w, south, e, north] = visibleBounds(v, s);
  const world = w === -180 && e === 180;
  const lon0 = world ? -180 : Math.floor(w / step) * step;
  const lon1 = world ? 180 : Math.ceil(e / step) * step;
  const lat0 = world ? -90 : Math.max(-90, Math.floor(south / step) * step);
  const lat1 = world ? 90 : Math.min(90, Math.ceil(north / step) * step);
  if ((lon1 - lon0) / step > 400 || (lat1 - lat0) / step > 400) return;
  ctx.strokeStyle = p.grid;
  ctx.lineWidth = 1;
  const n = 48;
  for (let lon = lon0; lon <= lon1 + 1e-9; lon += step) {
    const pts: [number, number][] = [];
    for (let i = 0; i <= n; i++) pts.push([lon, lat0 + ((lat1 - lat0) * i) / n]);
    strokeLine(ctx, v, s, pts);
  }
  for (let lat = lat0; lat <= lat1 + 1e-9; lat += step) {
    if (Math.abs(lat) > 89.9) continue;
    const pts: [number, number][] = [];
    for (let i = 0; i <= n * 2; i++) pts.push([lon0 + ((lon1 - lon0) * i) / (n * 2), lat]);
    strokeLine(ctx, v, s, pts);
  }
}

const stripeCache = new Map<string, CanvasPattern | null>();
function stripes(ctx: CanvasRenderingContext2D, color: string): CanvasPattern | null {
  if (stripeCache.has(color)) return stripeCache.get(color)!;
  const c = document.createElement('canvas');
  c.width = 8;
  c.height = 8;
  const g = c.getContext('2d')!;
  g.strokeStyle = color;
  g.globalAlpha = 0.45;
  g.lineWidth = 1.5;
  g.beginPath();
  for (const o of [-8, 0, 8]) {
    g.moveTo(o, 8);
    g.lineTo(o + 8, 0);
  }
  g.stroke();
  const pattern = ctx.createPattern(c, 'repeat');
  stripeCache.set(color, pattern);
  return pattern;
}

function pill(ctx: CanvasRenderingContext2D, p: Palette, text: string, x: number, y: number, strong: boolean, taken: { x: number; y: number; w: number; h: number }[], force: boolean) {
  ctx.font = `${strong ? 600 : 500} 12px ${p.font}`;
  const w = ctx.measureText(text).width + 14;
  const h = 22;
  const box = { x, y: y - h / 2, w, h };
  if (!force && taken.some((t) => box.x < t.x + t.w && box.x + box.w > t.x && box.y < t.y + t.h && box.y + box.h > t.y)) return;
  taken.push(box);
  ctx.save();
  ctx.shadowColor = 'rgba(15,23,42,0.18)';
  ctx.shadowBlur = 6;
  ctx.shadowOffsetY = 1;
  ctx.beginPath();
  ctx.roundRect(box.x, box.y, w, h, 6);
  ctx.fillStyle = strong ? p.text : p.card;
  ctx.fill();
  ctx.shadowColor = 'transparent';
  ctx.fillStyle = strong ? p.card : p.text;
  ctx.textAlign = 'left';
  ctx.textBaseline = 'middle';
  ctx.fillText(text, box.x + 7, y + 0.5);
  ctx.restore();
}

/* ---- the frame ------------------------------------------------------------------------------------------------- */

export const CLUSTER_UNTIL_ZOOM = 13.5;
const LABEL_FROM_ZOOM = 14.5;

export function drawFrame(ctx: CanvasRenderingContext2D, v: View, s: Size, scene: Scene, p: Palette): Target[] {
  const { w, h } = s;
  const cx = w / 2;
  const cy = h / 2;
  const fills = v.r > Math.hypot(w, h);
  ctx.clearRect(0, 0, w, h);

  // space, a soft atmosphere, then the sea
  if (!fills) {
    ctx.fillStyle = p.page;
    ctx.fillRect(0, 0, w, h);
    const glow = ctx.createRadialGradient(cx, cy, v.r * 0.96, cx, cy, v.r * 1.12);
    glow.addColorStop(0, 'rgba(0,80,150,0.14)');
    glow.addColorStop(1, 'rgba(0,80,150,0)');
    ctx.fillStyle = glow;
    ctx.beginPath();
    ctx.arc(cx, cy, v.r * 1.12, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.save();
  if (!fills) {
    ctx.beginPath();
    ctx.arc(cx, cy, v.r, 0, Math.PI * 2);
    ctx.clip();
    const sea = ctx.createRadialGradient(cx - v.r * 0.35, cy - v.r * 0.4, v.r * 0.1, cx, cy, v.r);
    sea.addColorStop(0, p.sea);
    sea.addColorStop(1, shade(p.sea, -0.06));
    ctx.fillStyle = sea;
    ctx.fillRect(0, 0, w, h);
  } else {
    ctx.fillStyle = p.sea;
    ctx.fillRect(0, 0, w, h);
  }

  // land
  ctx.fillStyle = p.land;
  ctx.strokeStyle = p.coast;
  ctx.lineWidth = 0.8;
  for (const ring of scene.land) {
    if (ringPath(ctx, v, s, ring)) {
      ctx.fill();
      ctx.stroke();
    }
  }
  drawGraticule(ctx, v, s, p);
  drawStates(ctx, v, s, p, scene.states, Math.log2((v.r * 2 * Math.PI) / 256));
  ctx.restore();

  if (!fills) {
    ctx.beginPath();
    ctx.arc(cx, cy, v.r, 0, Math.PI * 2);
    ctx.strokeStyle = 'rgba(15,23,42,0.12)';
    ctx.lineWidth = 1;
    ctx.stroke();
  }

  const zoom = Math.log2((v.r * 2 * Math.PI) / 256);
  const taken: { x: number; y: number; w: number; h: number }[] = [];

  // facility outlines and names
  if (zoom >= 10.5) {
    ctx.save();
    ctx.setLineDash([4, 3]);
    for (const f of scene.facilities) {
      if (!ringPath(ctx, v, s, f.ring)) continue;
      ctx.fillStyle = 'rgba(71,85,105,0.04)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(71,85,105,0.5)';
      ctx.lineWidth = 1.2;
      ctx.stroke();
    }
    ctx.restore();
    if (zoom >= 11.5) {
      for (const f of scene.facilities) {
        const top = f.ring.reduce((a, b) => (b[1] > a[1] ? b : a));
        const lon = f.ring.reduce((a, b) => a + b[0], 0) / f.ring.length;
        const [x, y, fc] = project(v, s, lon, top[1]);
        if (fc < 0) continue;
        ctx.font = `600 12px ${p.font}`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'bottom';
        ctx.lineWidth = 3;
        ctx.strokeStyle = 'rgba(255,255,255,0.9)';
        ctx.strokeText(f.name, x, y - 4);
        ctx.fillStyle = p.muted;
        ctx.fillText(f.name, x, y - 4);
      }
    }
  }

  // hazard zones
  for (const z of scene.hazards) {
    const color = p.hazards[z.kind];
    if (!ringPath(ctx, v, s, circleRing([z.longitude, z.latitude], z.radiusM, 72))) continue;
    const pattern = stripes(ctx, color);
    if (pattern) {
      ctx.fillStyle = pattern;
      ctx.fill();
    }
    ctx.strokeStyle = color;
    ctx.lineWidth = 1.5;
    ctx.stroke();
    if (zoom >= 12.5) {
      const [x, y, fc] = project(v, s, z.longitude, z.latitude + z.radiusM / 111_320);
      if (fc >= 0) {
        ctx.font = `600 11px ${p.font}`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'bottom';
        ctx.lineWidth = 3;
        ctx.strokeStyle = 'rgba(255,255,255,0.9)';
        const label = `${HAZARD_LABEL[z.kind]} · ${formatRadius(z.radiusM)}`;
        ctx.strokeText(label, x, y - 3);
        ctx.fillStyle = color;
        ctx.fillText(label, x, y - 3);
      }
    }
  }

  // heat over unverified heaters, fading out as the pins take over
  if (scene.heat.length > 0 && zoom < 12.5) {
    const alpha = Math.min(1, Math.max(0, (12.5 - zoom) / 3));
    for (const u of scene.heat) {
      const [x, y, fc] = project(v, s, u.at![0], u.at![1]);
      if (fc < 0) continue;
      const rad = 30;
      const g = ctx.createRadialGradient(x, y, 0, x, y, rad);
      const c = u.band === 'low' ? '220,38,38' : '245,158,11';
      g.addColorStop(0, `rgba(${c},${0.22 * alpha})`);
      g.addColorStop(1, `rgba(${c},0)`);
      ctx.fillStyle = g;
      ctx.fillRect(x - rad, y - rad, rad * 2, rad * 2);
    }
  }

  // you are here
  if (scene.me) {
    if (ringPath(ctx, v, s, circleRing(scene.me.at, Math.max(scene.me.accuracyM, 15)))) {
      ctx.fillStyle = 'rgba(0,80,150,0.1)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(0,80,150,0.35)';
      ctx.lineWidth = 1;
      ctx.stroke();
    }
    const [x, y, fc] = project(v, s, scene.me.at[0], scene.me.at[1]);
    if (fc >= 0) {
      ctx.beginPath();
      ctx.arc(x, y, 7, 0, Math.PI * 2);
      ctx.fillStyle = p.primary;
      ctx.fill();
      ctx.strokeStyle = '#ffffff';
      ctx.lineWidth = 2.5;
      ctx.stroke();
    }
  }

  // heaters: clustered when they crowd, pins otherwise
  const placed: { u: MapUnit; x: number; y: number }[] = [];
  for (const u of scene.units) {
    if (!u.at) continue;
    const [x, y, fc] = project(v, s, u.at[0], u.at[1]);
    if (fc < 0.02 || x < -60 || y < -60 || x > w + 60 || y > h + 80) continue;
    placed.push({ u, x, y });
  }
  const targets: Target[] = [];
  const clusterOn = !scene.compact && zoom < CLUSTER_UNTIL_ZOOM && zoom < MAX_ZOOM;
  const used = new Set<number>();
  const groups: { members: typeof placed }[] = [];
  for (const a of placed) {
    if (used.has(a.u.id)) continue;
    used.add(a.u.id);
    const members = [a];
    if (clusterOn) {
      for (const b of placed) {
        if (used.has(b.u.id)) continue;
        if (Math.hypot(a.x - b.x, a.y - b.y) < 42) {
          used.add(b.u.id);
          members.push(b);
        }
      }
    }
    groups.push({ members });
  }

  const pins: { u: MapUnit; x: number; y: number }[] = [];
  for (const g of groups) {
    if (g.members.length === 1) {
      pins.push(g.members[0]!);
      continue;
    }
    const x = g.members.reduce((t, m) => t + m.x, 0) / g.members.length;
    const y = g.members.reduce((t, m) => t + m.y, 0) / g.members.length;
    const counts = { low: 0, part: 0, done: 0 };
    for (const m of g.members) counts[m.u.band] += 1;
    const hot = g.members.some((m) => m.u.id === scene.hotId);
    const r = drawCluster(ctx, p, x, y, counts, hot);
    targets.push({ kind: 'cluster', ids: g.members.map((m) => m.u.id), x, y, r });
  }

  // calm pins first, then the hovered and the selected on top
  const rank = (u: MapUnit) => (u.id === scene.selectedId ? 2 : u.id === scene.hotId ? 1 : 0);
  pins.sort((a, b) => rank(a.u) - rank(b.u) || a.y - b.y);
  for (const { u, x, y } of pins) {
    const on = u.id === scene.hotId || u.id === scene.selectedId;
    drawPin(ctx, p, x, y, u.band, u.glyph, on ? 1.25 : 1, on);
    targets.push({ kind: 'unit', id: u.id, x, y: y - 23, r: 16 });
  }

  // labels: every pin once zoomed in, otherwise the hovered and the selected one
  const labelAll = !scene.compact && zoom >= LABEL_FROM_ZOOM;
  for (const { u, x, y } of [...pins].reverse()) {
    const on = u.id === scene.hotId || u.id === scene.selectedId;
    if (!on && !labelAll) continue;
    const text = u.row.equipmentNumber ?? `Equipment ${u.id}`;
    pill(ctx, p, on && u.row.equipmentTagNumber ? `${text}  ${u.row.equipmentTagNumber}` : text, x + (on ? 22 : 17), y - (on ? 30 : 24), on, taken, on);
  }

  return targets.reverse();
}

/** A hex colour lighter (+) or darker (-) by `amount` (0 to 1). */
function shade(hex: string, amount: number): string {
  const m = /^#?([0-9a-f]{6})$/i.exec(hex.trim());
  if (!m) return hex;
  const n = parseInt(m[1]!, 16);
  const f = (c: number) => Math.max(0, Math.min(255, Math.round(c + 255 * amount)));
  return `rgb(${f(n >> 16)},${f((n >> 8) & 255)},${f(n & 255)})`;
}

