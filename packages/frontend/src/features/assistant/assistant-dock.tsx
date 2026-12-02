/**
 * Where the panel sits: a right-hand drawer that pushes the page (resizable 440 to 640 px), or a floating window the
 * person drags anywhere (drag the docked header to pop it out), or the full page at #/assistant.
 */
import clsx from 'clsx';
import { useEffect, useLayoutEffect, useRef, useState, type PointerEvent as ReactPointerEvent } from 'react';

import { useHashRoute } from '@/hooks/use-hash-route';

import { useAssistant, useAssistantMaybe, type FloatBox } from './assistant-context';
import { AssistantPanel } from './assistant-panel';

const clampBox = (f: FloatBox): FloatBox => {
  const w = Math.min(f.w, window.innerWidth - 16);
  const h = Math.min(f.h, window.innerHeight - 16);
  const x = f.x < 0 ? window.innerWidth - w - 24 : Math.min(Math.max(8, f.x), window.innerWidth - w - 8);
  const y = Math.min(Math.max(8, f.y), window.innerHeight - h - 8);
  return { x, y, w, h };
};

/** Placed in the app shell beside <main>. Nothing outside the provider (screens tested on their own). */
export function AssistantDock() {
  return useAssistantMaybe() ? <Dock /> : null;
}

function Dock() {
  const a = useAssistant();
  const route = useHashRoute();
  const onPage = route.match?.route.id === 'assistant';
  const drag = useRef<{ x: number; y: number; w: number } | null>(null);
  const pop = useRef<{ x: number; y: number } | null>(null);

  if (onPage) return null;
  if (a.mode === 'floating') return a.open ? <FloatingWindow /> : null;

  const onResizeDown = (e: ReactPointerEvent<HTMLDivElement>) => {
    drag.current = { x: e.clientX, w: a.width, y: 0 };
    e.currentTarget.setPointerCapture(e.pointerId);
  };

  // Dragging the docked header pops the panel out into a window under the pointer.
  const onHeaderDown = (e: ReactPointerEvent<HTMLElement>) => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button')) return;
    pop.current = { x: e.clientX, y: e.clientY };
    const move = (ev: PointerEvent) => {
      const p = pop.current;
      if (!p || Math.hypot(ev.clientX - p.x, ev.clientY - p.y) < 8) return;
      pop.current = null;
      window.removeEventListener('pointermove', move);
      a.setMode('floating', clampBox({ x: ev.clientX - 200, y: ev.clientY - 20, w: 420, h: Math.min(640, window.innerHeight - 120) }));
    };
    const up = () => {
      pop.current = null;
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
  };

  return (
    <aside
      aria-label="EquipmentIQ"
      className={clsx(
        // Always mounted while docked, so it slides; hidden from everyone (visibility) once closed.
        'fixed inset-y-0 right-0 z-40 flex shrink-0 overflow-hidden border-l border-border bg-card shadow-xl transition-[width,opacity,visibility] duration-200 ease-out motion-reduce:transition-none md:relative md:inset-auto md:z-auto md:h-full md:shadow-none',
        a.open ? 'visible opacity-100' : 'invisible border-l-0 opacity-0'
      )}
      style={{ width: a.open ? `min(100vw, ${a.width}px)` : 0 }}
    >
      <div
        role="separator"
        aria-orientation="vertical"
        aria-label="Resize EquipmentIQ"
        aria-valuemin={440}
        aria-valuemax={640}
        aria-valuenow={a.width}
        tabIndex={0}
        onPointerDown={onResizeDown}
        onPointerMove={(e) => drag.current && a.setWidth(drag.current.w + (drag.current.x - e.clientX))}
        onPointerUp={() => (drag.current = null)}
        onKeyDown={(e) => {
          if (e.key === 'ArrowLeft') a.setWidth(a.width + 24);
          else if (e.key === 'ArrowRight') a.setWidth(a.width - 24);
        }}
        className="group absolute inset-y-0 left-0 z-10 hidden w-[6px] cursor-col-resize touch-none md:block"
      >
        <span className="absolute inset-y-0 left-0 w-[2px] bg-primary opacity-0 transition-opacity duration-150 group-hover:opacity-60 group-focus-visible:opacity-100" />
      </div>
      {/* A fixed width inside, so the content does not reflow while the drawer slides. */}
      <div className="h-full shrink-0" style={{ width: `min(100vw, ${a.width}px)` }}>
        <AssistantPanel variant="docked" onHeaderPointerDown={onHeaderDown} />
      </div>
    </aside>
  );
}

function FloatingWindow() {
  const a = useAssistant();
  const [box, setBox] = useState(() => clampBox(a.float));
  const latest = useRef(box);
  useLayoutEffect(() => {
    latest.current = box;
  });
  const drag = useRef<{ x: number; y: number; bx: number; by: number } | null>(null);
  const size = useRef<{ x: number; y: number; w: number; h: number } | null>(null);

  useEffect(() => {
    const onResize = () => setBox((b) => clampBox(b));
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, []);

  const onHeaderDown = (e: ReactPointerEvent<HTMLElement>) => {
    if (e.button !== 0 || (e.target as HTMLElement).closest('button')) return;
    drag.current = { x: e.clientX, y: e.clientY, bx: box.x, by: box.y };
    const move = (ev: PointerEvent) => {
      const d = drag.current;
      if (d) setBox((b) => clampBox({ ...b, x: d.bx + ev.clientX - d.x, y: d.by + ev.clientY - d.y }));
    };
    const up = () => {
      drag.current = null;
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      a.setFloat(latest.current);
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
  };

  return (
    <div
      className="assistant-in fixed z-50 overflow-hidden rounded-xl border border-border bg-card shadow-2xl"
      style={{ left: box.x, top: box.y, width: box.w, height: box.h }}
    >
      <AssistantPanel variant="floating" onHeaderPointerDown={onHeaderDown} />
      {/* Resize from the bottom-right corner. */}
      <div
        aria-hidden="true"
        className="absolute bottom-0 right-0 h-[16px] w-[16px] cursor-nwse-resize touch-none"
        onPointerDown={(e) => {
          size.current = { x: e.clientX, y: e.clientY, w: box.w, h: box.h };
          e.currentTarget.setPointerCapture(e.pointerId);
        }}
        onPointerMove={(e) => {
          const s = size.current;
          if (s) setBox((b) => clampBox({ ...b, w: Math.max(360, s.w + e.clientX - s.x), h: Math.max(420, s.h + e.clientY - s.y) }));
        }}
        onPointerUp={() => {
          size.current = null;
          a.setFloat(latest.current);
        }}
      >
        <svg viewBox="0 0 16 16" className="h-full w-full text-muted-foreground/60">
          <path d="M14 6v8H6M14 10v4h-4" fill="none" stroke="currentColor" strokeWidth="1.2" />
        </svg>
      </div>
    </div>
  );
}

/** #/assistant: the same conversation, full page. */
export function AssistantPage() {
  return (
    <div className="h-[calc(100dvh-8rem)] overflow-hidden rounded-lg border border-border">
      <AssistantPanel variant="page" />
    </div>
  );
}
