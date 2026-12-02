/**
 * S-4 Equipment, Map view. The same heaters as List view (the search, the Filter panel and the stats cards decide
 * which), drawn on a map beside a results panel that lists only what is in view.
 *
 *   ┌──────────────────────────── map (~65%) ───────────────────────────┬── results (~35%, 360 px+) ──┐
 *   │ near-me notice                                   zoom · fit · me · │ 42 heaters in view   sort ▾ │
 *   │                                                           layers  │ ☑ Search as I move the map  │
 *   │            pins, clusters, facility outlines, zones               │ 8 heaters have no location  │
 *   │ legend                                                            │ rows …                      │
 *   └───────────────────────────────────────────────────────────────────┴─────────────────────────────┘
 *
 * Data: `fetchEquipmentMap` (coordinates, facility outlines, hazard zones) joined to the search rows by equipment id.
 */
import clsx from 'clsx';
import { Check, ChevronsLeft, ChevronsRight, Crosshair, Layers, LocateFixed, MapPinOff, Maximize2, Minus, Plus } from 'lucide-react';
import { useCallback, useEffect, useMemo, useRef, useState, type KeyboardEvent as ReactKeyboardEvent, type PointerEvent as ReactPointerEvent } from 'react';

import { ErrorState } from '@/components/states';
import { badge, button, inputCompact } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';

import type { SearchRow } from '../equipment-api';
import type { Selection } from '../facets';
import { fetchEquipmentMap } from './map-api';
import { GlobeCanvas, type MapHandle, type MapPopup } from './globe-canvas';
import { boundsOf, inBounds, joinUnits, milesBetween, SORTS, sortUnits, unitName, unitsInZone, type Bounds, type MapUnit, type SortKey } from './map-model';
import { Legend, LayersPanel, PinIcon, UnitPopover, ZonePopover, type LayerState } from './map-overlays';
import { setLocated } from './location-index';

/** Where "Near me" lands when the browser's position is far from every heater (the sample data is synthetic). */
const SAMPLE_POSITION: [number, number] = [-103.768, 32.199];
const FAR_MILES = 150;

const PANEL_MIN = 360;
const PANEL_MAX = 640;
const PANEL_KEY = 'atlas.equipment-map.panel';

type Rows = { status: 'loading' } | { status: 'error'; message: string; retry: () => void } | { status: 'too-many'; total: number } | { status: 'ready'; rows: SearchRow[] };

export interface EquipmentMapProps {
  rows: Rows;
  selection: Selection;
  /** `focus` (equipment id) and `near` from the address: opened from a record or from Home. */
  focusId: number | null;
  nearMe: boolean;
  /** The address carried focus/near; called once they are used, so a reload does not repeat them. */
  onParamsUsed: () => void;
  /** The banner "N heaters have no location": List view, filtered to them. */
  onShowNoLocation: () => void;
  onClearFilters: () => void;
}

type Picked = { kind: 'unit'; id: number } | { kind: 'zone'; id: string } | null;
type Me = { at: [number, number]; accuracyM: number; sample: boolean };
type NearNotice = { tone: 'info' | 'warning'; text: string } | null;

function readPanelWidth(): number {
  try {
    const v = Number(window.localStorage.getItem(PANEL_KEY));
    return v >= PANEL_MIN && v <= PANEL_MAX ? v : 400;
  } catch {
    return 400;
  }
}

export function EquipmentMap({ rows, selection, focusId, nearMe, onParamsUsed, onShowNoLocation, onClearFilters }: EquipmentMapProps) {
  const data = useLoad('equipment-map', fetchEquipmentMap);
  const map = useRef<MapHandle>(null);

  const [layers, setLayers] = useState<LayerState>({ unverified: true, hazards: false });
  const [layersOpen, setLayersOpen] = useState(false);
  const [follow, setFollow] = useState(true);
  const [listBounds, setListBounds] = useState<Bounds | null>(null);
  const [center, setCenter] = useState<[number, number] | null>(null);
  const [sort, setSort] = useState<SortKey>('verification');
  const [hot, setHot] = useState<{ id: number; from: 'pin' | 'row' } | null>(null);
  const [picked, setPicked] = useState<Picked>(null);
  const [me, setMe] = useState<Me | null>(null);
  const [notice, setNotice] = useState<NearNotice>(null);
  const [ready, setReady] = useState(false);
  const [panelWidth, setPanelWidth] = useState(readPanelWidth);
  const [collapsed, setCollapsed] = useState(false);

  const mapData = data.status === 'ready' ? data.data : null;
  const rowList = rows.status === 'ready' ? rows.rows : null;

  useEffect(() => {
    if (mapData) setLocated(mapData.locations.filter((l) => l.latitude !== null && l.longitude !== null).map((l) => l.equipmentId));
  }, [mapData]);

  // "Fully verified" chosen in the stats cards or the panel: hiding verified heaters would hide them all, so the layer pauses.
  const unverifiedPaused = (selection['verificationPct'] ?? []).includes('done');
  const unverifiedOn = layers.unverified && !unverifiedPaused;

  const units = useMemo(() => (mapData && rowList ? joinUnits(rowList, mapData) : []), [mapData, rowList]);
  const located = useMemo(() => units.filter((u) => u.at), [units]);
  const noLocation = units.length - located.length;
  const shown = useMemo(() => (unverifiedOn ? located.filter((u) => u.band !== 'done') : located), [located, unverifiedOn]);
  const heat = useMemo(() => (unverifiedOn ? shown : []), [shown, unverifiedOn]);
  const hazards = useMemo(() => (mapData && layers.hazards ? mapData.hazardZones : []), [mapData, layers.hazards]);
  const unverifiedCount = useMemo(() => located.filter((u) => u.band !== 'done').length, [located]);

  const origin = me?.at ?? center;
  const inView = useMemo(() => {
    const list = listBounds ? shown.filter((u) => inBounds(u.at!, listBounds)) : shown;
    return sortUnits(list, sort, origin);
  }, [shown, listBounds, sort, origin]);

  const byId = useMemo(() => new Map(units.map((u) => [u.id, u])), [units]);
  const initialBounds = useMemo(() => {
    if (!mapData) return null;
    const focus = focusId !== null ? byId.get(focusId) : undefined;
    if (focus?.at) return [focus.at[0] - 0.01, focus.at[1] - 0.008, focus.at[0] + 0.01, focus.at[1] + 0.008] as Bounds;
    return boundsOf(mapData.locations.filter((l) => l.latitude !== null).map((l) => [l.longitude!, l.latitude!]));
    // Read only when the map is made; later changes move it through the handle.
  }, [mapData, byId, focusId]);

  /* ---- selection and popover */

  const selectUnit = useCallback(
    (id: number, pan: boolean) => {
      const u = byId.get(id);
      if (!u?.at) return;
      setPicked({ kind: 'unit', id });
      if (pan) map.current?.flyTo(u.at, 14.5);
    },
    [byId]
  );
  const closePopover = useCallback(() => setPicked(null), []);

  useEffect(() => {
    if (!picked) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setPicked(null);
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [picked]);

  const popup: MapPopup | null = useMemo(() => {
    if (!picked || !mapData) return null;
    if (picked.kind === 'unit') {
      const u = byId.get(picked.id);
      if (!u?.at) return null;
      return { key: `u${u.id}`, at: u.at, content: <UnitPopover unit={u} onClose={closePopover} /> };
    }
    const zone = mapData.hazardZones.find((z) => z.zoneId === picked.id);
    if (!zone) return null;
    return {
      key: `z${zone.zoneId}`,
      at: [zone.longitude, zone.latitude],
      content: <ZonePopover zone={zone} inside={unitsInZone(zone, located)} onPick={(id) => selectUnit(id, true)} onClose={closePopover} />,
    };
  }, [picked, mapData, byId, located, closePopover, selectUnit]);

  /* ---- near me */

  const locate = useCallback(() => {
    const land = (at: [number, number], accuracyM: number, sample: boolean, text: string | null) => {
      setMe({ at, accuracyM, sample });
      setSort('distance');
      setNotice(text ? { tone: 'info', text } : null);
      map.current?.flyTo(at, 12.5);
    };
    if (!('geolocation' in navigator)) {
      setNotice({ tone: 'warning', text: 'This browser cannot share your location. Pan the map to your area instead.' });
      return;
    }
    setNotice({ tone: 'info', text: 'Finding your location…' });
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        const at: [number, number] = [pos.coords.longitude, pos.coords.latitude];
        const near = located.some((u) => milesBetween(at, u.at!) <= FAR_MILES);
        if (near || located.length === 0) land(at, pos.coords.accuracy, false, null);
        else land(SAMPLE_POSITION, 120, true, 'You are outside the sample area, so Near me shows a sample position near Red Mesa CTB.');
      },
      (err) => {
        setNotice({
          tone: 'warning',
          text:
            err.code === err.PERMISSION_DENIED
              ? 'Location is blocked for ATLAS. To use Near me, allow location from the icon at the left of the address bar, then try again.'
              : 'Your location is not available right now. Try again, or pan the map to your area.',
        });
      },
      { enableHighAccuracy: true, timeout: 10_000, maximumAge: 60_000 }
    );
  }, [located]);

  /* ---- map events */

  const onMoveEnd = useCallback(
    (b: Bounds) => {
      setCenter([(b[0] + b[2]) / 2, (b[1] + b[3]) / 2]);
      if (follow) setListBounds(b);
    },
    [follow]
  );
  const onHoverPin = useCallback((id: number | null) => setHot(id === null ? null : { id, from: 'pin' }), []);
  const onSelectPin = useCallback((id: number) => selectUnit(id, true), [selectUnit]);
  const onSelectZone = useCallback((id: string) => setPicked({ kind: 'zone', id }), []);
  // Opened from a record (focus) or from Home (near): acted on once the map is up, then dropped from the address.
  const onReady = useCallback(() => {
    setReady(true);
    if (focusId === null && !nearMe) return;
    if (focusId !== null) selectUnit(focusId, true);
    if (nearMe) {
      setLayers((l) => ({ ...l, unverified: true }));
      locate();
    }
    onParamsUsed();
  }, [focusId, nearMe, selectUnit, locate, onParamsUsed]);

  const fitResults = () => {
    const b = boundsOf(shown.map((u) => u.at!));
    if (b) map.current?.fitTo(b);
  };

  const toggleFollow = (on: boolean) => {
    setFollow(on);
    if (on) setListBounds(map.current?.bounds() ?? null);
  };

  /* ---- results panel resize */

  const savePanelWidth = (w: number) => {
    const v = Math.round(Math.min(PANEL_MAX, Math.max(PANEL_MIN, w)));
    setPanelWidth(v);
    try {
      window.localStorage.setItem(PANEL_KEY, String(v));
    } catch {
      // Remembering the width is a convenience only.
    }
  };
  const drag = useRef<{ x: number; w: number } | null>(null);
  const onDragStart = (e: ReactPointerEvent<HTMLDivElement>) => {
    drag.current = { x: e.clientX, w: panelWidth };
    e.currentTarget.setPointerCapture(e.pointerId);
  };
  const onDragMove = (e: ReactPointerEvent<HTMLDivElement>) => {
    if (drag.current) savePanelWidth(drag.current.w + (drag.current.x - e.clientX));
  };
  const onDragKey = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    if (e.key === 'ArrowLeft') savePanelWidth(panelWidth + 24);
    else if (e.key === 'ArrowRight') savePanelWidth(panelWidth - 24);
    else return;
    e.preventDefault();
  };

  /* ---- render */

  if (rows.status === 'too-many') {
    return (
      <MapFrame>
        <div className="m-auto max-w-md p-600 text-center">
          <p className="text-400 font-semibold">Too many heaters to map</p>
          <p className="mt-200 text-300 text-muted-foreground">
            This search matches {rows.total.toLocaleString()} heaters. Narrow it with a facility or a column box first, then the map shows them.
          </p>
        </div>
      </MapFrame>
    );
  }
  if (rows.status === 'error' || data.status === 'error') {
    const err = rows.status === 'error' ? rows : data.status === 'error' ? data : null;
    return (
      <MapFrame>
        <div className="m-auto w-full max-w-lg p-600">
          <ErrorState title="The map could not load" message={err?.message ?? ''} onRetry={err?.retry} />
        </div>
      </MapFrame>
    );
  }

  const loadingList = rows.status === 'loading' || data.status !== 'ready' || !ready;

  return (
    <MapFrame>
      {/* Map */}
      <div className="relative h-[60vh] min-w-0 flex-1 [container-type:size] md:h-auto">
        {mapData && rowList ? (
          <GlobeCanvas
            ref={map}
            data={mapData}
            units={shown}
            heat={heat}
            hazards={hazards}
            me={me}
            hotId={hot?.id ?? null}
            selectedId={picked?.kind === 'unit' ? picked.id : null}
            popup={popup}
            onHover={onHoverPin}
            onSelectUnit={onSelectPin}
            onSelectZone={onSelectZone}
            onBackground={closePopover}
            onMoveEnd={onMoveEnd}
            onReady={onReady}
            initialBounds={initialBounds}
          />
        ) : (
          <div aria-hidden="true" className="eqmap-skeleton absolute inset-0 overflow-hidden" />
        )}

        {notice ? (
          <p
            role="status"
            className={clsx(
              'absolute left-300 right-[4.5rem] top-300 z-10 max-w-md rounded-md border px-300 py-200 text-200 shadow-sm',
              notice.tone === 'warning' ? 'border-warning-border bg-warning text-warning-foreground' : 'border-info-border bg-info text-info-foreground'
            )}
          >
            {notice.text}
            <button type="button" className="ml-200 font-semibold underline underline-offset-2" onClick={() => setNotice(null)}>
              Dismiss
            </button>
          </p>
        ) : null}

        <div className="pointer-events-none absolute right-300 top-300 z-10 flex flex-col items-end gap-200">
          <div className="pointer-events-auto flex flex-col overflow-hidden rounded-lg border border-border bg-card shadow-sm">
            <MapButton label="Zoom in" onClick={() => map.current?.zoomBy(1)}>
              <Plus aria-hidden="true" className="icon-size-200" />
            </MapButton>
            <MapButton label="Zoom out" onClick={() => map.current?.zoomBy(-1)} divided>
              <Minus aria-hidden="true" className="icon-size-200" />
            </MapButton>
          </div>
          <div className="pointer-events-auto flex flex-col overflow-hidden rounded-lg border border-border bg-card shadow-sm">
            <MapButton label="Fit to results" onClick={fitResults}>
              <Maximize2 aria-hidden="true" className="icon-size-200" />
            </MapButton>
            <MapButton label="Near me" onClick={locate} divided pressed={me !== null}>
              <LocateFixed aria-hidden="true" className="icon-size-200" />
            </MapButton>
            <MapButton label="Layers" onClick={() => setLayersOpen(!layersOpen)} divided pressed={layersOpen}>
              <Layers aria-hidden="true" className="icon-size-200" />
            </MapButton>
          </div>
          {layersOpen ? (
            <LayersPanel
              layers={layers}
              unverifiedCount={unverifiedCount}
              hazardCount={mapData?.hazardZones.length ?? 0}
              unverifiedPaused={unverifiedPaused}
              onChange={setLayers}
              onClose={() => setLayersOpen(false)}
            />
          ) : null}
        </div>

        <div className="pointer-events-none absolute bottom-500 left-300 z-10">
          <Legend />
        </div>
      </div>

      {/* Results */}
      {collapsed ? (
        <div className="flex shrink-0 flex-row items-center justify-between gap-200 border-t border-border p-200 md:w-[3rem] md:flex-col md:justify-start md:border-l md:border-t-0">
          <button type="button" className={`${button.small} px-200`} aria-label="Show the results list" title="Show the results list" onClick={() => setCollapsed(false)}>
            <ChevronsLeft aria-hidden="true" className="icon-size-200" />
          </button>
          <span className="text-200 font-semibold tabular-nums md:[writing-mode:vertical-rl]">{inView.length} in view</span>
        </div>
      ) : (
        <>
          <div
            role="separator"
            aria-orientation="vertical"
            aria-label="Resize the results list"
            aria-valuemin={PANEL_MIN}
            aria-valuemax={PANEL_MAX}
            aria-valuenow={panelWidth}
            tabIndex={0}
            onPointerDown={onDragStart}
            onPointerMove={onDragMove}
            onPointerUp={() => (drag.current = null)}
            onKeyDown={onDragKey}
            className="group relative hidden w-[6px] shrink-0 cursor-col-resize touch-none border-l border-border focus-visible:outline-none md:block"
          >
            <span className="absolute inset-y-0 -left-[1px] w-[3px] bg-primary opacity-0 transition-opacity duration-200 group-hover:opacity-60 group-focus-visible:opacity-100" />
          </div>
          <aside aria-label="Heaters in view" className="flex min-h-0 w-full shrink-0 flex-col border-t border-border md:w-[var(--panel-w)] md:border-t-0" style={{ ['--panel-w' as string]: `${panelWidth}px` }}>
            <ResultsPanel
              units={inView}
              loading={loadingList}
              follow={follow}
              onFollow={toggleFollow}
              sort={sort}
              onSort={setSort}
              hasOrigin={origin !== null}
              noLocation={noLocation}
              onShowNoLocation={onShowNoLocation}
              hotId={hot?.id ?? null}
              scrollToHot={hot?.from === 'pin'}
              selectedId={picked?.kind === 'unit' ? picked.id : null}
              onHover={(id) => setHot(id === null ? null : { id, from: 'row' })}
              onOpen={(id) => selectUnit(id, true)}
              onZoomOut={() => map.current?.zoomBy(-2)}
              onClearFilters={onClearFilters}
              onCollapse={() => setCollapsed(true)}
            />
          </aside>
        </>
      )}
    </MapFrame>
  );
}

function MapFrame({ children }: { children: React.ReactNode }) {
  return (
    <section aria-label="Equipment map" className="flex min-h-[28rem] flex-col overflow-hidden rounded-lg border border-border bg-card md:min-h-[32rem] md:min-w-0 md:flex-1 md:flex-row">
      {children}
    </section>
  );
}

function MapButton({ label, onClick, divided, pressed, children }: { label: string; onClick: () => void; divided?: boolean; pressed?: boolean; children: React.ReactNode }) {
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      aria-pressed={pressed}
      onClick={onClick}
      className={clsx(
        'flex h-[34px] w-[34px] items-center justify-center text-foreground transition-colors duration-200 hover:bg-hover-overlay focus-visible:relative focus-visible:z-10 focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ring',
        divided && 'border-t border-border',
        pressed && 'bg-primary-subtle-bg text-primary'
      )}
    >
      {children}
    </button>
  );
}

/* ---- results panel -------------------------------------------------------------------------------------------- */

const BAND_BADGE = { low: badge.danger, part: badge.warning, done: badge.success } as const;

function ResultsPanel(p: {
  units: readonly MapUnit[];
  loading: boolean;
  follow: boolean;
  onFollow: (on: boolean) => void;
  sort: SortKey;
  onSort: (s: SortKey) => void;
  hasOrigin: boolean;
  noLocation: number;
  onShowNoLocation: () => void;
  hotId: number | null;
  scrollToHot: boolean;
  selectedId: number | null;
  onHover: (id: number | null) => void;
  onOpen: (id: number) => void;
  onZoomOut: () => void;
  onClearFilters: () => void;
  onCollapse: () => void;
}) {
  const listRef = useRef<HTMLUListElement>(null);

  // Hovering a pin brings its row into view.
  useEffect(() => {
    if (!p.scrollToHot || p.hotId === null) return;
    listRef.current?.querySelector(`[data-unit="${p.hotId}"]`)?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }, [p.hotId, p.scrollToHot]);

  const count = p.units.length;
  return (
    <>
      <div className="shrink-0 space-y-300 border-b border-border px-400 py-400">
        <div className="flex items-center justify-between gap-300">
          <h2 className="text-400 font-semibold" aria-live="polite">
            {p.loading ? 'Finding heaters…' : `${count} ${count === 1 ? 'heater' : 'heaters'} in view`}
          </h2>
          <button type="button" className={`${button.small} hidden px-200 md:inline-flex`} aria-label="Hide the results list" title="Hide the results list" onClick={p.onCollapse}>
            <ChevronsRight aria-hidden="true" className="icon-size-200" />
          </button>
        </div>
        <div className="flex flex-wrap items-center justify-between gap-300">
          <label className="inline-flex cursor-pointer items-center gap-200 text-300">
            <input type="checkbox" className="icon-size-200 shrink-0 accent-primary" checked={p.follow} onChange={(e) => p.onFollow(e.target.checked)} />
            Search as I move the map
          </label>
          <label className="flex items-center gap-200 text-200 text-muted-foreground">
            Sort
            <select className={`${inputCompact} w-auto`} value={p.sort} onChange={(e) => p.onSort(e.target.value as SortKey)}>
              {SORTS.map((s) => (
                <option key={s.key} value={s.key} disabled={s.key === 'distance' && !p.hasOrigin}>
                  {s.label}
                </option>
              ))}
            </select>
          </label>
        </div>
        {p.noLocation > 0 ? (
          <button
            type="button"
            onClick={p.onShowNoLocation}
            className="flex w-full items-center gap-200 rounded-md border border-warning-border bg-warning px-300 py-200 text-left text-300 text-warning-foreground transition-colors hover:border-warning-solid"
          >
            <MapPinOff aria-hidden="true" className="icon-size-200 shrink-0" />
            <span className="flex-1">
              {p.noLocation === 1 ? '1 heater has no location' : `${p.noLocation} heaters have no location`}
            </span>
            <span className="text-200 font-semibold underline underline-offset-2">Show in list</span>
          </button>
        ) : null}
      </div>

      {p.loading ? (
        <ul aria-hidden="true" className="min-h-0 flex-1 space-y-100 overflow-hidden p-200">
          {Array.from({ length: 7 }, (_, i) => (
            <li key={i} className="flex animate-pulse items-center gap-300 rounded-md px-300 py-300 motion-reduce:animate-none">
              <span className="h-[30px] w-[24px] rounded-full bg-muted" />
              <span className="flex-1 space-y-200">
                <span className="block h-[10px] w-2/3 rounded bg-muted" />
                <span className="block h-[8px] w-1/2 rounded bg-muted" />
              </span>
              <span className="h-[18px] w-[44px] rounded bg-muted" />
            </li>
          ))}
        </ul>
      ) : count === 0 ? (
        <div className="flex flex-1 flex-col items-center justify-center gap-300 px-600 py-800 text-center">
          <Crosshair aria-hidden="true" className="icon-size-400 text-muted-foreground" />
          <p className="text-400 font-semibold">No heaters in this area</p>
          <p className="max-w-xs text-300 text-muted-foreground">Zoom out to see more of the map, or clear the filters to bring every heater back.</p>
          <div className="mt-100 flex gap-200">
            <button type="button" className={button.secondary} onClick={p.onZoomOut}>
              Zoom out
            </button>
            <button type="button" className={button.ghost} onClick={p.onClearFilters}>
              Clear filters
            </button>
          </div>
        </div>
      ) : (
        <ul ref={listRef} className="min-h-0 flex-1 overflow-y-auto p-200" onMouseLeave={() => p.onHover(null)}>
          {p.units.map((u) => {
            const r = u.row;
            const pct = u.pct === null ? null : Math.round(u.pct);
            const on = p.hotId === u.id || p.selectedId === u.id;
            return (
              <li key={u.id} data-unit={u.id}>
                <button
                  type="button"
                  aria-label={unitName(u)}
                  aria-current={p.selectedId === u.id ? 'true' : undefined}
                  onMouseEnter={() => p.onHover(u.id)}
                  onFocus={() => p.onHover(u.id)}
                  onClick={() => p.onOpen(u.id)}
                  className={clsx(
                    'flex w-full items-center gap-300 rounded-md px-300 py-300 text-left transition-colors duration-200 focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ring',
                    on ? 'bg-row-hover' : 'hover:bg-row-hover',
                    p.selectedId === u.id && 'shadow-[inset_3px_0_0_var(--color-primary)]'
                  )}
                >
                  <span className="flex h-[38px] w-[30px] shrink-0 items-center justify-center">
                    <PinIcon unit={u} size={0.7} />
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="flex min-w-0 items-center gap-200">
                      <span className="id-plate shrink-0">{r.equipmentNumber ?? u.id}</span>
                      <span className="truncate text-300 font-medium">{r.equipmentTagNumber ?? ''}</span>
                    </span>
                    <span className="mt-100 flex min-w-0 gap-200 text-200 text-muted-foreground">
                      <span className="truncate">{u.loc?.facility ?? 'Facility not set'}</span>
                      <span aria-hidden="true">/</span>
                      <span className="truncate">{r.manufacturer ?? 'Manufacturer not set'}</span>
                    </span>
                  </span>
                  <span className="flex shrink-0 flex-col items-end gap-100">
                    <span className={clsx(BAND_BADGE[u.band], 'tabular-nums')}>
                      {u.band === 'done' ? <Check aria-hidden="true" className="icon-size-100" /> : null}
                      {pct === null ? '—' : `${pct}%`}
                    </span>
                    {r.openRequestCount > 0 ? (
                      <span className="text-200 tabular-nums text-muted-foreground">{r.openRequestCount === 1 ? '1 open request' : `${r.openRequestCount} open requests`}</span>
                    ) : null}
                  </span>
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </>
  );
}
