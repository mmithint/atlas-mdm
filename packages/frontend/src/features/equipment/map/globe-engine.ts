/**
 * The globe's maths, with no drawing and no React: an orthographic projection (the earth as seen from space),
 * its inverse, the camera ("view"), fitting a set of points, and the "fly to" path between two views.
 *
 * A view is the point at the centre of the screen and the globe's radius in pixels. Zooming is changing the radius:
 * a few hundred pixels shows the whole earth, millions of pixels show a well pad.
 */

const D = Math.PI / 180;

export interface View {
  /** Centre of the screen, degrees. */
  lon: number;
  lat: number;
  /** The globe's radius in CSS pixels. */
  r: number;
}

export interface Size {
  w: number;
  h: number;
}

/** A projected point: screen x, y and how far it faces the viewer (negative = behind the globe). */
export type Projected = [x: number, y: number, facing: number];

export function project(v: View, s: Size, lon: number, lat: number): Projected {
  const l = (lon - v.lon) * D;
  const p = lat * D;
  const p0 = v.lat * D;
  const cosP = Math.cos(p);
  const facing = Math.sin(p0) * Math.sin(p) + Math.cos(p0) * cosP * Math.cos(l);
  const x = v.r * cosP * Math.sin(l);
  const y = v.r * (Math.cos(p0) * Math.sin(p) - Math.sin(p0) * cosP * Math.cos(l));
  return [s.w / 2 + x, s.h / 2 - y, facing];
}

const wrapLon = (lon: number): number => ((((lon + 180) % 360) + 360) % 360) - 180;

/** The place under a screen point, or null off the globe. */
export function unproject(v: View, s: Size, sx: number, sy: number): [number, number] | null {
  const x = sx - s.w / 2;
  const y = s.h / 2 - sy;
  const rho = Math.hypot(x, y);
  if (rho > v.r) return null;
  if (rho === 0) return [v.lon, v.lat];
  const c = Math.asin(rho / v.r);
  const p0 = v.lat * D;
  const lat = Math.asin(Math.cos(c) * Math.sin(p0) + (y * Math.sin(c) * Math.cos(p0)) / rho) / D;
  const lon = v.lon + Math.atan2(x * Math.sin(c), rho * Math.cos(p0) * Math.cos(c) - y * Math.sin(p0) * Math.sin(c)) / D;
  return [wrapLon(lon), lat];
}

/** Web-map zoom levels (0 = whole world in 256 px) to globe radius, so callers can keep thinking in zoom levels. */
export const rFromZoom = (z: number): number => (256 * 2 ** z) / (2 * Math.PI);
export const zoomFromR = (r: number): number => Math.log2((r * 2 * Math.PI) / 256);

export const MAX_ZOOM = 18;
export const rMin = (s: Size): number => Math.max(60, Math.min(s.w, s.h) * 0.36);
export const rMax = (): number => rFromZoom(MAX_ZOOM);
export const clampR = (s: Size, r: number): number => Math.min(rMax(), Math.max(rMin(s), r));
export const clampLat = (lat: number): number => Math.max(-85, Math.min(85, lat));

/* ---- vectors, for centres and paths across the sphere -------------------------------------------------------- */

type Vec = [number, number, number];
const toVec = (lon: number, lat: number): Vec => [Math.cos(lat * D) * Math.cos(lon * D), Math.cos(lat * D) * Math.sin(lon * D), Math.sin(lat * D)];
const fromVec = ([x, y, z]: Vec): [number, number] => [Math.atan2(y, x) / D, Math.asin(Math.max(-1, Math.min(1, z / Math.hypot(x, y, z)))) / D];
const dot = (a: Vec, b: Vec) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

/** The angle between two places, radians. */
export const angleBetween = (a: [number, number], b: [number, number]): number => Math.acos(Math.max(-1, Math.min(1, dot(toVec(...a), toVec(...b)))));

function slerp(a: [number, number], b: [number, number], t: number): [number, number] {
  const va = toVec(...a);
  const vb = toVec(...b);
  const omega = Math.acos(Math.max(-1, Math.min(1, dot(va, vb))));
  if (omega < 1e-9) return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
  const s = Math.sin(omega);
  const ka = Math.sin((1 - t) * omega) / s;
  const kb = Math.sin(t * omega) / s;
  return fromVec([va[0] * ka + vb[0] * kb, va[1] * ka + vb[1] * kb, va[2] * ka + vb[2] * kb]);
}

/** The view that shows every point with `pad` px to spare, no closer than `maxZoom`. */
export function fitView(s: Size, points: readonly [number, number][], pad = 64, maxZoom = 15): View | null {
  if (points.length === 0) return null;
  const sum: Vec = [0, 0, 0];
  for (const p of points) {
    const v = toVec(...p);
    sum[0] += v[0];
    sum[1] += v[1];
    sum[2] += v[2];
  }
  const [lon, lat] = fromVec(sum);
  let reach = 0;
  for (const p of points) reach = Math.max(reach, angleBetween([lon, lat], p));
  const room = Math.max(40, Math.min(s.w, s.h) / 2 - pad);
  const r = reach < 1e-9 ? rFromZoom(maxZoom) : room / Math.sin(Math.min(reach, Math.PI / 2));
  return { lon, lat: clampLat(lat), r: Math.min(clampR(s, r), rFromZoom(maxZoom)) };
}

/* ---- fly to ---------------------------------------------------------------------------------------------------- */

const easeInOut = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2);

export interface Flight {
  from: View;
  to: View;
  start: number;
  duration: number;
  /** How far the camera pulls back in the middle (log radius), so both ends are in sight during a long hop. */
  lift: number;
}

export function planFlight(s: Size, from: View, to: View, now: number, reducedMotion: boolean): Flight {
  const omega = angleBetween([from.lon, from.lat], [to.lon, to.lat]);
  const rSee = (Math.min(s.w, s.h) / 2) / Math.sin(Math.min(omega / 2 + 0.02, Math.PI / 2));
  const avg = (Math.log(from.r) + Math.log(to.r)) / 2;
  const lift = Math.max(0, avg - Math.log(Math.max(rSee, rMin(s))));
  const zoomSpan = Math.abs(Math.log2(to.r / from.r));
  const duration = reducedMotion ? 0 : Math.min(2600, Math.max(500, 450 + zoomSpan * 110 + omega * 900 + lift * 120));
  return { from, to, start: now, duration, lift };
}

/** Where the camera is along a flight, and whether it has landed. */
export function flightAt(f: Flight, now: number): { view: View; done: boolean } {
  if (f.duration <= 0) return { view: f.to, done: true };
  const t = Math.min(1, (now - f.start) / f.duration);
  const e = easeInOut(t);
  const [lon, lat] = slerp([f.from.lon, f.from.lat], [f.to.lon, f.to.lat], e);
  const logR = Math.log(f.from.r) + (Math.log(f.to.r) - Math.log(f.from.r)) * e - f.lift * Math.sin(Math.PI * e);
  return { view: { lon, lat, r: Math.exp(logR) }, done: t >= 1 };
}

/* ---- what is on screen ----------------------------------------------------------------------------------------- */

/** West, south, east, north of what the screen shows; the whole world while the globe does not fill the screen. */
export function visibleBounds(v: View, s: Size): [number, number, number, number] {
  const world: [number, number, number, number] = [-180, -90, 180, 90];
  if (v.r < Math.hypot(s.w, s.h) / 2) return world;
  const pts: [number, number][] = [];
  for (const fx of [0, 0.5, 1]) {
    for (const fy of [0, 0.5, 1]) {
      const g = unproject(v, s, fx * s.w, fy * s.h);
      if (!g) return world;
      pts.push(g);
    }
  }
  const lons = pts.map((p) => p[0]);
  const lats = pts.map((p) => p[1]);
  return [Math.min(...lons), Math.min(...lats), Math.max(...lons), Math.max(...lats)];
}

/** Drag by (dx, dy) screen pixels: the ground follows the pointer. */
export function panBy(v: View, dx: number, dy: number): View {
  const lat = clampLat(v.lat + dy / v.r / D);
  const lon = wrapLon(v.lon - dx / (v.r * Math.max(Math.cos(v.lat * D), 0.15)) / D);
  return { ...v, lon, lat };
}

/** Zoom by `factor` keeping the place under (sx, sy) still. */
export function zoomAround(v: View, s: Size, factor: number, sx: number, sy: number): View {
  const r = clampR(s, v.r * factor);
  const before = unproject(v, s, sx, sy);
  const next = { ...v, r };
  const after = unproject(next, s, sx, sy);
  if (!before || !after) return next;
  return { lon: wrapLon(v.lon + (before[0] - after[0])), lat: clampLat(v.lat + (before[1] - after[1])), r };
}

/* ---- land and US states (TopoJSON from world-atlas and us-atlas: Natural Earth and US Census, public domain) --- */

interface Topology {
  transform?: { scale: [number, number]; translate: [number, number] };
  arcs: [number, number][][];
  objects: Record<string, { type: string; geometries: { type: string; arcs: number[][][] | number[][]; properties?: { name?: string } }[] }>;
}

/** One area of a TopoJSON object: its name and its rings of [lon, lat]. */
export interface Area {
  name: string;
  rings: [number, number][][];
}

/** Decodes one object of a TopoJSON file into named areas. A few lines instead of a library. */
export function topoAreas(topo: Topology, object: string): Area[] {
  const [sx, sy] = topo.transform?.scale ?? [1, 1];
  const [tx, ty] = topo.transform?.translate ?? [0, 0];
  const arcs = topo.arcs.map((arc) => {
    if (!topo.transform) return arc;
    let x = 0;
    let y = 0;
    return arc.map(([dx, dy]) => {
      x += dx;
      y += dy;
      return [x * sx + tx, y * sy + ty] as [number, number];
    });
  });
  const ring = (ids: number[]): [number, number][] => {
    const out: [number, number][] = [];
    ids.forEach((id, i) => {
      const a = id >= 0 ? arcs[id]! : [...arcs[~id]!].reverse();
      out.push(...(i === 0 ? a : a.slice(1)));
    });
    return out;
  };
  return (topo.objects[object]?.geometries ?? []).map((g) => {
    const rings: [number, number][][] = [];
    if (g.type === 'Polygon') for (const r of g.arcs as number[][]) rings.push(ring(r));
    if (g.type === 'MultiPolygon') for (const poly of g.arcs as number[][][]) for (const r of poly) rings.push(ring(r));
    return { name: g.properties?.name ?? '', rings };
  });
}

/** Every land ring, unnamed. */
export const landRings = (topo: Topology): [number, number][][] => topoAreas(topo, 'land').flatMap((a) => a.rings);

const readTopo = (file: string): Promise<Topology> =>
  fetch(`${import.meta.env.BASE_URL}geo/${file}`).then((r) => (r.ok ? (r.json() as Promise<Topology>) : Promise.reject(new Error(String(r.status)))));

let landPromise: Promise<[number, number][][]> | null = null;
let statesPromise: Promise<State[]> | null = null;

/** The land outlines, read once from the app's own copy (public/geo). Empty when unreachable: the globe still works. */
export function loadLand(): Promise<[number, number][][]> {
  landPromise ??= readTopo('land-110m.json')
    .then(landRings)
    .catch(() => []);
  return landPromise;
}

/** A US state: its outline, its bounding box (for quick tests) and where its name sits at country scale. */
export interface State extends Area {
  box: [number, number, number, number];
  labelAt: [number, number];
}

const ringArea = (r: readonly [number, number][]): number => {
  let a = 0;
  for (let i = 0, j = r.length - 1; i < r.length; j = i++) a += (r[j]![0] + r[i]![0]) * (r[j]![1] - r[i]![1]);
  return Math.abs(a / 2);
};

/** The centre of a ring's area (falls back to the average of its points for a degenerate ring). */
function ringCentroid(r: readonly [number, number][]): [number, number] {
  let a = 0;
  let cx = 0;
  let cy = 0;
  for (let i = 0, j = r.length - 1; i < r.length; j = i++) {
    const f = r[j]![0] * r[i]![1] - r[i]![0] * r[j]![1];
    a += f;
    cx += (r[j]![0] + r[i]![0]) * f;
    cy += (r[j]![1] + r[i]![1]) * f;
  }
  if (Math.abs(a) < 1e-12) return [r.reduce((t, p) => t + p[0], 0) / r.length, r.reduce((t, p) => t + p[1], 0) / r.length];
  return [cx / (3 * a), cy / (3 * a)];
}

/** The US state outlines, read once (public/geo). Empty when unreachable. */
export function loadStates(): Promise<State[]> {
  statesPromise ??= readTopo('us-states-10m.json')
    .then((t) =>
      topoAreas(t, 'states').map((a) => {
        const all = a.rings.flat();
        const box: [number, number, number, number] = [
          Math.min(...all.map((p) => p[0])),
          Math.min(...all.map((p) => p[1])),
          Math.max(...all.map((p) => p[0])),
          Math.max(...all.map((p) => p[1])),
        ];
        const main = a.rings.reduce((best, r) => (ringArea(r) > ringArea(best) ? r : best), a.rings[0] ?? []);
        return { ...a, box, labelAt: ringCentroid(main) };
      })
    )
    .catch(() => []);
  return statesPromise;
}

/** Whether [lon, lat] is inside an area (even-odd over all its rings, so holes count). */
export function inArea(pt: [number, number], rings: readonly [number, number][][]): boolean {
  let inside = false;
  for (const r of rings) {
    for (let i = 0, j = r.length - 1; i < r.length; j = i++) {
      const [xi, yi] = r[i]!;
      const [xj, yj] = r[j]!;
      if (yi > pt[1] !== yj > pt[1] && pt[0] < ((xj - xi) * (pt[1] - yi)) / (yj - yi) + xi) inside = !inside;
    }
  }
  return inside;
}
