/**
 * The Equipment map as a globe, drawn on a canvas with no map library (globe-engine.ts does the maths,
 * globe-draw.ts the drawing). On load it flies in from space to fit the heaters; clicking a pin, a cluster or a
 * hazard zone flies to it. Drag to turn the globe, wheel or +/- to zoom, arrow keys to pan. With reduced motion
 * every flight is a cut.
 *
 * It draws what it is given and reports back what happens; the Equipment map component decides everything else.
 */
import {
  forwardRef,
  useEffect,
  useImperativeHandle,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
  type MouseEvent as ReactMouseEvent,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from 'react';

import { GripHorizontal } from 'lucide-react';

import { drawFrame, readPalette, type Palette, type Scene, type Target } from './globe-draw';
import { clampR, fitView, flightAt, loadLand, loadStates, panBy, planFlight, project, rFromZoom, unproject, visibleBounds, zoomAround, type Flight, type Size, type State, type View } from './globe-engine';
import { circleRing, metresBetween, unitName, type Bounds, type MapUnit } from './map-model';
import type { EquipmentMapData, HazardZone } from './map-types';
import './equipment-map.css';

export interface MapHandle {
  fitTo: (b: Bounds, maxZoom?: number) => void;
  flyTo: (at: [number, number], zoom?: number) => void;
  zoomBy: (delta: number) => void;
  bounds: () => Bounds | null;
  center: () => [number, number] | null;
}

export interface MapPopup {
  at: [number, number];
  key: string;
  content: ReactNode;
}

interface Props {
  data: EquipmentMapData | null;
  units: readonly MapUnit[];
  heat?: readonly MapUnit[];
  hazards?: readonly HazardZone[];
  me?: { at: [number, number]; accuracyM: number } | null;
  /** Small fixed dots (Home's mini map). */
  dots?: readonly { at: [number, number]; band: MapUnit['band'] }[];
  hotId?: number | null;
  selectedId?: number | null;
  popup?: MapPopup | null;
  onHover?: (id: number | null) => void;
  onSelectUnit?: (id: number) => void;
  onSelectZone?: (zoneId: string) => void;
  onBackground?: () => void;
  onMoveEnd?: (b: Bounds) => void;
  onReady?: () => void;
  /** Where the first flight lands; null = fit `units`. */
  initialBounds?: Bounds | null;
  /** A still picture (no input, no flight): the mini maps. */
  still?: { center: [number, number]; zoom: number };
  label?: string;
}

const corners = (b: Bounds): [number, number][] => [
  [b[0], b[1]],
  [b[2], b[3]],
  [b[0], b[3]],
  [b[2], b[1]],
];

const reducedMotion = () => typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

export const GlobeCanvas = forwardRef<MapHandle, Props>(function GlobeCanvas(props, ref) {
  const root = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const popupBox = useRef<HTMLDivElement>(null);
  // Where the person dragged the popover, relative to where it would sit; it follows its pin from there.
  const popMove = useRef<{ key: string | null; dx: number; dy: number }>({ key: null, dx: 0, dy: 0 });
  const popDrag = useRef<{ x: number; y: number; dx: number; dy: number } | null>(null);
  const live = useRef(props);
  const view = useRef<View>({ lon: -100, lat: 30, r: 200 });
  const size = useRef<Size>({ w: 0, h: 0 });
  const flight = useRef<Flight | null>(null);
  const raf = useRef(0);
  const targets = useRef<Target[]>([]);
  const land = useRef<[number, number][][]>([]);
  const states = useRef<State[]>([]);
  const palette = useRef<Palette | null>(null);
  const started = useRef(false);
  const hover = useRef<number | null>(null);
  const moveTimer = useRef(0);
  const drag = useRef<{ x: number; y: number; sx: number; sy: number; moved: boolean } | null>(null);
  const [announce, setAnnounce] = useState('');
  const interactive = !props.still;

  /* ---- the loop: draw on demand, keep drawing while flying */

  const draw = () => {
    const c = canvas.current;
    const ctx = c?.getContext('2d');
    const s = size.current;
    if (!c || !ctx || s.w === 0) return;
    palette.current ??= readPalette();
    const dpr = window.devicePixelRatio || 1;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const p = live.current;
    const scene: Scene = {
      units: p.units,
      heat: p.heat ?? [],
      facilities: p.data?.facilities ?? [],
      hazards: p.hazards ?? [],
      me: p.me ?? null,
      land: land.current,
      states: states.current,
      hotId: p.hotId ?? null,
      selectedId: p.selectedId ?? null,
      compact: !!p.still,
    };
    targets.current = drawFrame(ctx, view.current, s, scene, palette.current);
    if (p.dots?.length) drawDots(ctx, view.current, s, p.dots, palette.current);
    placePopup();
  };

  const tick = (now: number) => {
    raf.current = 0;
    const f = flight.current;
    if (f) {
      const { view: v, done } = flightAt(f, now);
      view.current = v;
      if (done) {
        flight.current = null;
        emitMove();
      }
    }
    draw();
    if (flight.current) schedule();
  };

  const schedule = () => {
    if (!raf.current) raf.current = requestAnimationFrame(tick);
  };

  const emitMove = () => {
    window.clearTimeout(moveTimer.current);
    moveTimer.current = window.setTimeout(() => live.current.onMoveEnd?.(visibleBounds(view.current, size.current) as Bounds), 60);
  };

  const flyTo = (to: View) => {
    flight.current = planFlight(size.current, view.current, { ...to, r: clampR(size.current, to.r) }, performance.now(), reducedMotion());
    schedule();
  };

  /** The popover sits above its point, or below it near the top edge, and stays inside the map. */
  const placePopup = () => {
    const box = popupBox.current;
    const pop = live.current.popup;
    if (!box) return;
    if (!pop) {
      box.style.visibility = 'hidden';
      return;
    }
    const s = size.current;
    const [x, y, f] = project(view.current, s, pop.at[0], pop.at[1]);
    if (f < 0 || x < 0 || x > s.w || y < 0 || y > s.h + 40) {
      box.style.visibility = 'hidden';
      return;
    }
    // Beside the pin, never over it: to its right, or to its left when there is no room; level with the pin's head.
    const bw = box.offsetWidth;
    const bh = box.offsetHeight;
    const gap = 56;
    const head = y - 24;
    if (popMove.current.key !== pop.key) popMove.current = { key: pop.key, dx: 0, dy: 0 };
    let left = x + gap;
    if (left + bw > s.w - 8) left = x - gap - bw;
    left = Math.min(Math.max(8, left + popMove.current.dx), Math.max(8, s.w - bw - 8));
    const top = Math.min(Math.max(8, head - bh / 2 + popMove.current.dy), Math.max(8, s.h - bh - 8));
    box.style.transform = `translate(${Math.round(left)}px, ${Math.round(top)}px)`;
    box.style.visibility = 'visible';
  };

  /* ---- what the parent can ask for */

  useImperativeHandle(ref, () => ({
    fitTo: (b, maxZoom = 14) => {
      const v = fitView(size.current, corners(b), 64, maxZoom);
      if (v) flyTo(v);
    },
    flyTo: (at, zoom) => flyTo({ lon: at[0], lat: at[1], r: zoom === undefined ? Math.max(view.current.r, rFromZoom(14)) : rFromZoom(zoom) }),
    zoomBy: (delta) => flyTo({ ...view.current, r: view.current.r * 2 ** delta }),
    bounds: () => (size.current.w ? (visibleBounds(view.current, size.current) as Bounds) : null),
    center: () => [view.current.lon, view.current.lat],
  }));

  // Every render: the latest props for the handlers, and a fresh frame.
  useLayoutEffect(() => {
    live.current = props;
    schedule();
  });

  /* ---- size, first view, land, theme */

  useEffect(() => {
    const el = root.current;
    const c = canvas.current;
    if (!el || !c) return;
    const resize = () => {
      const w = el.clientWidth;
      const h = el.clientHeight;
      if (w === 0 || h === 0) return;
      const dpr = window.devicePixelRatio || 1;
      c.width = Math.round(w * dpr);
      c.height = Math.round(h * dpr);
      c.style.width = `${w}px`;
      c.style.height = `${h}px`;
      size.current = { w, h };
      if (!started.current) {
        started.current = true;
        start();
      } else {
        view.current = { ...view.current, r: clampR(size.current, view.current.r) };
        emitMove();
      }
      draw();
    };
    const start = () => {
      const p = live.current;
      if (p.still) {
        view.current = { lon: p.still.center[0], lat: p.still.center[1], r: rFromZoom(p.still.zoom) };
        p.onReady?.();
        return;
      }
      const pts = p.initialBounds ? corners(p.initialBounds) : p.units.filter((u) => u.at).map((u) => u.at!);
      const target = fitView(size.current, pts) ?? { lon: -100, lat: 35, r: rFromZoom(3) };
      if (reducedMotion()) {
        view.current = target;
        emitMove();
      } else {
        // From space, a little to the east, then in: one orchestrated moment on load.
        view.current = { lon: target.lon + 55, lat: Math.max(-30, Math.min(40, target.lat * 0.5 + 8)), r: clampR(size.current, 0) };
        window.setTimeout(() => flyTo(target), 250);
      }
      p.onReady?.();
    };
    const ro = new ResizeObserver(resize);
    ro.observe(el);
    resize();
    let alive = true;
    void loadLand().then((rings) => {
      if (!alive) return;
      land.current = rings;
      schedule();
    });
    void loadStates().then((list) => {
      if (!alive) return;
      states.current = list;
      schedule();
    });
    // The palette follows the light/dark theme.
    const mo = new MutationObserver(() => {
      palette.current = null;
      schedule();
    });
    mo.observe(document.documentElement, { attributes: true, attributeFilter: ['class', 'data-theme'] });
    return () => {
      alive = false;
      ro.disconnect();
      mo.disconnect();
      cancelAnimationFrame(raf.current);
      raf.current = 0;
      window.clearTimeout(moveTimer.current);
    };
    // Set up once; the loop reads the latest props through `live`.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  /* ---- input */

  const local = (e: { clientX: number; clientY: number }) => {
    const r = canvas.current!.getBoundingClientRect();
    return [e.clientX - r.left, e.clientY - r.top] as const;
  };

  const hitAt = (x: number, y: number): Target | null => targets.current.find((t) => Math.hypot(t.x - x, t.y - y) <= t.r) ?? null;

  const setHover = (id: number | null) => {
    if (hover.current === id) return;
    hover.current = id;
    live.current.onHover?.(id);
    const u = id === null ? undefined : live.current.units.find((x) => x.id === id);
    setAnnounce(u ? unitName(u) : '');
  };

  const click = (x: number, y: number) => {
    const t = hitAt(x, y);
    if (t?.kind === 'unit') {
      live.current.onSelectUnit?.(t.id);
      return;
    }
    if (t?.kind === 'cluster') {
      const pts = live.current.units.filter((u) => t.ids.includes(u.id) && u.at).map((u) => u.at!);
      const v = fitView(size.current, pts, 90, 16.5);
      if (v) flyTo({ ...v, r: Math.max(v.r, view.current.r * 2.2) });
      return;
    }
    const geo = unproject(view.current, size.current, x, y);
    const zone = geo ? (live.current.hazards ?? []).find((z) => metresBetween(geo, [z.longitude, z.latitude]) <= z.radiusM) : undefined;
    if (zone) {
      const v = fitView(size.current, circleRing([zone.longitude, zone.latitude], zone.radiusM, 16), 120, 17);
      if (v) flyTo(v);
      live.current.onSelectZone?.(zone.zoneId);
      return;
    }
    live.current.onBackground?.();
  };

  useEffect(() => {
    const c = canvas.current;
    if (!c || !interactive) return;
    const onWheel = (e: WheelEvent) => {
      e.preventDefault();
      flight.current = null;
      const [x, y] = local(e);
      const factor = Math.exp(-e.deltaY * (e.deltaMode === 1 ? 0.05 : 0.0022));
      view.current = zoomAround(view.current, size.current, factor, x, y);
      schedule();
      emitMove();
    };
    c.addEventListener('wheel', onWheel, { passive: false });
    return () => c.removeEventListener('wheel', onWheel);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [interactive]);

  const onPointerDown = (e: ReactPointerEvent<HTMLCanvasElement>) => {
    if (!interactive || e.button !== 0) return;
    const [x, y] = local(e);
    drag.current = { x, y, sx: x, sy: y, moved: false };
    flight.current = null;
    e.currentTarget.setPointerCapture(e.pointerId);
  };

  const onPointerMove = (e: ReactPointerEvent<HTMLCanvasElement>) => {
    if (!interactive) return;
    const [x, y] = local(e);
    const d = drag.current;
    if (d) {
      if (!d.moved && Math.hypot(x - d.sx, y - d.sy) < 4) return;
      d.moved = true;
      view.current = panBy(view.current, x - d.x, y - d.y);
      d.x = x;
      d.y = y;
      e.currentTarget.style.cursor = 'grabbing';
      schedule();
      return;
    }
    const t = hitAt(x, y);
    e.currentTarget.style.cursor = t ? 'pointer' : 'grab';
    setHover(t?.kind === 'unit' ? t.id : null);
  };

  const onPointerUp = (e: ReactPointerEvent<HTMLCanvasElement>) => {
    const d = drag.current;
    drag.current = null;
    if (!d) return;
    e.currentTarget.style.cursor = 'grab';
    if (d.moved) emitMove();
    else click(...local(e));
  };

  const onDoubleClick = (e: ReactMouseEvent<HTMLCanvasElement>) => {
    if (!interactive) return;
    const [x, y] = local(e);
    flyTo(zoomAround(view.current, size.current, 2, x, y));
  };

  const onKeyDown = (e: ReactKeyboardEvent<HTMLCanvasElement>) => {
    if (!interactive) return;
    const step = 120;
    const moves: Record<string, [number, number]> = { ArrowLeft: [step, 0], ArrowRight: [-step, 0], ArrowUp: [0, step], ArrowDown: [0, -step] };
    if (moves[e.key]) {
      const [dx, dy] = moves[e.key]!;
      flyTo(panBy(view.current, dx, dy));
    } else if (e.key === '+' || e.key === '=') {
      flyTo({ ...view.current, r: view.current.r * 2 });
    } else if (e.key === '-' || e.key === '_') {
      flyTo({ ...view.current, r: view.current.r / 2 });
    } else return;
    e.preventDefault();
  };

  return (
    <div ref={root} className="eqmap-root relative h-full w-full overflow-hidden">
      <canvas
        ref={canvas}
        className="block touch-none select-none"
        style={{ cursor: interactive ? 'grab' : 'default' }}
        tabIndex={interactive ? 0 : -1}
        role={interactive ? 'application' : 'img'}
        aria-roledescription={interactive ? 'globe' : undefined}
        aria-label={
          props.label ??
          'Globe of heaters. Drag or use the arrow keys to move, plus and minus to zoom. Each heater is also in the results list, where Enter opens it.'
        }
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerUp}
        onPointerLeave={() => !drag.current && setHover(null)}
        onDoubleClick={onDoubleClick}
        onKeyDown={onKeyDown}
      />
      {interactive ? (
        <div
          ref={popupBox}
          className="eqmap-popover absolute left-0 top-0 z-20 cursor-grab touch-none rounded-xl border border-border bg-card shadow-lg"
          style={{ visibility: 'hidden' }}
          onPointerDown={(e) => {
            e.stopPropagation();
            // Grab it anywhere except its buttons, links and fields.
            if (e.button !== 0 || (e.target as HTMLElement).closest('a, input, select, textarea, button:not([data-grip])')) return;
            e.preventDefault(); // no text selection while dragging
            popDrag.current = { x: e.clientX, y: e.clientY, dx: popMove.current.dx, dy: popMove.current.dy };
            e.currentTarget.setPointerCapture(e.pointerId);
            e.currentTarget.style.cursor = 'grabbing';
          }}
          onPointerMove={(e) => {
            const d = popDrag.current;
            if (!d) return;
            popMove.current = { ...popMove.current, dx: d.dx + e.clientX - d.x, dy: d.dy + e.clientY - d.y };
            placePopup();
          }}
          onPointerUp={(e) => {
            popDrag.current = null;
            e.currentTarget.style.cursor = '';
          }}
        >
          {props.popup ? (
            <div key={props.popup.key}>
              <button
                type="button"
                data-grip
                aria-label="Move the pop-up. Use the arrow keys."
                title="Drag to move"
                className="flex h-[14px] w-full cursor-grab items-center justify-center rounded-t-xl text-muted-foreground/60 hover:text-muted-foreground focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ring active:cursor-grabbing"
                onKeyDown={(e) => {
                  const step: Record<string, [number, number]> = { ArrowLeft: [-16, 0], ArrowRight: [16, 0], ArrowUp: [0, -16], ArrowDown: [0, 16] };
                  const m = step[e.key];
                  if (!m) return;
                  e.preventDefault();
                  popMove.current = { ...popMove.current, dx: popMove.current.dx + m[0], dy: popMove.current.dy + m[1] };
                  placePopup();
                }}
              >
                <GripHorizontal aria-hidden="true" className="icon-size-200" />
              </button>
              {props.popup.content}
            </div>
          ) : null}
        </div>
      ) : null}
      <span className="sr-only" aria-live="polite">
        {announce}
      </span>
    </div>
  );
});

function drawDots(ctx: CanvasRenderingContext2D, v: View, s: Size, dots: readonly { at: [number, number]; band: MapUnit['band'] }[], p: Palette) {
  for (const d of dots) {
    const [x, y, f] = project(v, s, d.at[0], d.at[1]);
    if (f < 0) continue;
    ctx.beginPath();
    ctx.arc(x, y, 4.5, 0, Math.PI * 2);
    ctx.fillStyle = p.bands[d.band];
    ctx.fill();
    ctx.strokeStyle = '#ffffff';
    ctx.lineWidth = 1.5;
    ctx.stroke();
  }
}
