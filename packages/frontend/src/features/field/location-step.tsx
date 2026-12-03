import { Lock, LocateFixed } from 'lucide-react';
import { useCallback, useEffect, useState } from 'react';
import clsx from 'clsx';

import { ErrorState, LoadingState } from '@/components/states';
import { button, input } from '@/components/ui';

import { loadLocations, loadNearest, type CascadePart, type FieldLocation } from './field-api';
import { SEARCH_MODES, type SearchMode } from './field-model';
import { useKeyedLoad, type Load } from './use-keyed-load';

/** What the location step hands on: the Final Parent Location and how it was found. */
export interface LocationPick {
  mode: SearchMode;
  businessUnit: string;
  subAsset: string;
  /** The facility or well code picked (the FLOC). */
  placeCode: string;
  placeLabel: string;
  atlasFlocId: number;
  latitude: number | null;
  longitude: number | null;
}

function useList(part: CascadePart, bu: string, subAsset: string, enabled: boolean, all: boolean): { state: Load<FieldLocation[]>; retry: () => void } {
  const [attempt, setAttempt] = useState(0);
  const key = enabled ? JSON.stringify([part, bu, subAsset, all, attempt]) : null;
  const state = useKeyedLoad(key, () => loadLocations(part, bu, subAsset, all));
  return { state, retry: useCallback(() => setAttempt((n) => n + 1), []) };
}

const optionText = (l: FieldLocation) => (l.label && l.label !== l.code ? `${l.code} · ${l.label}` : l.code) + (l.heaterCount > 0 ? ` (${l.heaterCount} heater${l.heaterCount === 1 ? '' : 's'})` : '');

function CascadeSelect({
  id,
  label,
  state,
  value,
  onChange,
  onRetry,
}: {
  id: string;
  label: string;
  state: Load<FieldLocation[]>;
  value: string;
  onChange: (code: string, item: FieldLocation | null) => void;
  onRetry: () => void;
}) {
  if (state.status === 'idle') return null;
  return (
    <div className="flex flex-col gap-100">
      <label htmlFor={id} className="text-200 font-medium text-muted-foreground">
        {label}
      </label>
      {state.status === 'loading' ? <LoadingState rows={1} /> : null}
      {state.status === 'error' ? <ErrorState message={state.message} onRetry={onRetry} /> : null}
      {state.status === 'ready' ? (
        state.data.length === 0 ? (
          <p className="text-300 text-muted-foreground">Nothing to choose here. Try "Show all places".</p>
        ) : (
          <select
            id={id}
            className={input}
            value={value}
            onChange={(e) => onChange(e.target.value, state.data.find((d) => d.code === e.target.value) ?? null)}
          >
            <option value="">Choose…</option>
            {state.data.map((l) => (
              <option key={l.code} value={l.code}>
                {optionText(l)}
              </option>
            ))}
          </select>
        )
      ) : null}
    </div>
  );
}

export function LocationStep({ pick, onPick }: { pick: LocationPick | null; onPick: (pick: LocationPick | null) => void }) {
  const [mode, setMode] = useState<SearchMode | null>(pick?.mode ?? null);
  const [all, setAll] = useState(false);
  const [bu, setBu] = useState(pick?.businessUnit ?? '');
  const [subAsset, setSubAsset] = useState(pick?.subAsset ?? '');
  const def = SEARCH_MODES.find((m) => m.mode === mode) ?? null;
  const manual = def !== null && !def.geo;

  const buList = useList('BU', '', '', manual, all);
  const saList = useList('SUB_ASSET', bu, '', manual && bu !== '', all);
  const placeList = useList(def?.place ?? 'FACILITY', bu, subAsset, manual && bu !== '' && subAsset !== '', all);

  const chooseMode = (m: SearchMode) => {
    setMode(m);
    setBu('');
    setSubAsset('');
    onPick(null);
  };

  return (
    <div className="flex flex-col gap-400">
      <fieldset className="flex flex-col gap-200">
        <legend className="mb-100 text-300 font-semibold">How do you want to search for the Facility/Well?</legend>
        <div className="grid grid-cols-1 gap-200 sm:grid-cols-4">
          {SEARCH_MODES.map((m) => (
            <button
              key={m.mode}
              type="button"
              aria-pressed={mode === m.mode}
              className={clsx(mode === m.mode ? button.primary : button.secondary, 'justify-start')}
              onClick={() => chooseMode(m.mode)}
            >
              {m.geo ? <LocateFixed className="icon-size-300" aria-hidden /> : null}
              {m.label}
            </button>
          ))}
        </div>
      </fieldset>

      {manual && def ? (
        <div className="flex flex-col gap-300">
          <label className="flex items-center gap-200 text-300">
            <input type="checkbox" checked={all} onChange={(e) => setAll(e.target.checked)} />
            Show all places (also those without heaters)
          </label>
          <CascadeSelect
            id="fv-bu"
            label="Select Business Unit"
            state={buList.state}
            value={bu}
            onRetry={buList.retry}
            onChange={(code) => {
              setBu(code);
              setSubAsset('');
              onPick(null);
            }}
          />
          <CascadeSelect
            id="fv-sub-asset"
            label="Select Sub Asset"
            state={saList.state}
            value={subAsset}
            onRetry={saList.retry}
            onChange={(code) => {
              setSubAsset(code);
              onPick(null);
            }}
          />
          <CascadeSelect
            id="fv-place"
            label={def.place === 'WELL' ? 'Select Well' : 'Select Facility'}
            state={placeList.state}
            value={pick?.placeCode ?? ''}
            onRetry={placeList.retry}
            onChange={(code, item) =>
              onPick(
                item && item.atlasFlocId !== null
                  ? { mode: def.mode, businessUnit: bu, subAsset, placeCode: code, placeLabel: item.label, atlasFlocId: item.atlasFlocId, latitude: null, longitude: null }
                  : null
              )
            }
          />
        </div>
      ) : null}

      {def?.geo ? <NearestPicker key={def.mode} mode={def.mode} place={def.place} pick={pick} onPick={onPick} /> : null}

      <div className="flex flex-col gap-100">
        <span className="text-200 font-medium text-muted-foreground">Final Parent Location</span>
        <div className="flex min-h-800 items-center gap-200 rounded-md border border-divider bg-muted px-300 text-300" aria-live="polite">
          <Lock className="icon-size-300 text-muted-foreground" aria-label="Locked" />
          {pick ? (
            <span>
              <span className="font-medium">{pick.placeCode}</span>
              {pick.placeLabel && pick.placeLabel !== pick.placeCode ? <span className="text-muted-foreground"> · {pick.placeLabel}</span> : null}
            </span>
          ) : (
            <span className="text-muted-foreground">Filled in from your choice above</span>
          )}
        </div>
        {/* <p className="text-200 text-muted-foreground">Used only to find equipment; it never moves equipment.</p> */}
      </div>
    </div>
  );
}

type Position = { status: 'asking' } | { status: 'denied'; message: string } | { status: 'ready'; latitude: number; longitude: number };

/**
 * The List view of the two geolocation modes (D-109): the nearest places by distance. Standard and Satellite are shown
 * as not available in the POC (no outside map tiles).
 */
function NearestPicker({ mode, place, pick, onPick }: { mode: SearchMode; place: 'FACILITY' | 'WELL'; pick: LocationPick | null; onPick: (pick: LocationPick | null) => void }) {
  const [attempt, setAttempt] = useState(0);
  const [listAttempt, setListAttempt] = useState(0);
  const [answer, setAnswer] = useState<{ attempt: number; position: Position } | null>(null);
  const hasGeo = typeof navigator !== 'undefined' && 'geolocation' in navigator;

  useEffect(() => {
    if (!hasGeo) return;
    let current = true;
    navigator.geolocation.getCurrentPosition(
      (p) => current && setAnswer({ attempt, position: { status: 'ready', latitude: p.coords.latitude, longitude: p.coords.longitude } }),
      (err) =>
        current &&
        setAnswer({
          attempt,
          position: {
            status: 'denied',
            message: err.code === err.PERMISSION_DENIED ? 'Precise location is turned off for this app.' : 'The device could not find its location.',
          },
        }),
      { enableHighAccuracy: true, timeout: 15_000, maximumAge: 60_000 }
    );
    return () => {
      current = false;
    };
  }, [attempt, hasGeo]);

  const position: Position = !hasGeo
    ? { status: 'denied', message: 'This device gives no location.' }
    : answer && answer.attempt === attempt
      ? answer.position
      : { status: 'asking' };
  const listKey = position.status === 'ready' ? JSON.stringify([place, position.latitude, position.longitude, listAttempt]) : null;
  const list = useKeyedLoad(listKey, () =>
    position.status === 'ready' ? loadNearest(place, position.latitude, position.longitude) : Promise.resolve([])
  );

  return (
    <div className="flex flex-col gap-300">
      <p className="text-300 font-medium">
        {place === 'WELL' ? 'Select your well based on nearest location' : 'Select your facility based on nearest location'}
      </p>
      <div className="flex flex-wrap gap-200" role="group" aria-label="View">
        <button type="button" className={button.small} disabled title="Not available in the POC: a map needs an outside map service">
          Standard
        </button>
        <button type="button" className={button.small} disabled title="Not available in the POC: a map needs an outside map service">
          Satellite
        </button>
        <button type="button" className={clsx(button.small, 'border-ring text-link')} aria-pressed>
          List
        </button>
      </div>

      {position.status === 'asking' ? <LoadingState rows={2} /> : null}
      {position.status === 'denied' ? (
        <div role="alert" className="rounded-md border border-warning-border bg-warning px-300 py-200 text-300 text-warning-foreground">
          {position.message} Allow location access and{' '}
          <button type="button" className="underline" onClick={() => setAttempt((n) => n + 1)}>
            try again
          </button>
          , or choose a manual mode above.
        </div>
      ) : null}
      {list.status === 'loading' ? <LoadingState rows={3} /> : null}
      {list.status === 'error' ? <ErrorState message={list.message} onRetry={() => setListAttempt((n) => n + 1)} /> : null}
      {list.status === 'ready' ? (
        list.data.length === 0 ? (
          <p className="text-300 text-muted-foreground">No {place === 'WELL' ? 'well' : 'facility'} with coordinates was found.</p>
        ) : (
          <ul className="flex max-h-64 flex-col divide-y divide-divider overflow-y-auto rounded-md border border-border" aria-label={place === 'WELL' ? 'Nearest wells' : 'Nearest facilities'}>
            {list.data.map((l) => {
              const chosen = pick?.atlasFlocId === l.atlasFlocId;
              return (
                <li key={`${l.code}-${l.atlasFlocId ?? ''}`}>
                  <button
                    type="button"
                    aria-pressed={chosen}
                    className={clsx('flex w-full items-center gap-300 px-300 py-200 text-left text-300 hover:bg-row-hover', chosen && 'bg-row-hover font-medium')}
                    onClick={() =>
                      position.status === 'ready' && l.atlasFlocId !== null &&
                      onPick({
                        mode,
                        businessUnit: l.buCode ?? '',
                        subAsset: l.subAssetCode ?? '',
                        placeCode: l.code,
                        placeLabel: l.label,
                        atlasFlocId: l.atlasFlocId,
                        latitude: position.latitude,
                        longitude: position.longitude,
                      })
                    }
                  >
                    <span className="min-w-0 flex-1">
                      <span className="block truncate">{l.code}</span>
                      {l.label && l.label !== l.code ? <span className="block truncate text-200 text-muted-foreground">{l.label}</span> : null}
                    </span>
                    <span className="shrink-0 tabular-nums text-muted-foreground">{l.distanceMiles !== null ? `${l.distanceMiles.toFixed(1)} mi` : ''}</span>
                  </button>
                </li>
              );
            })}
          </ul>
        )
      ) : null}
    </div>
  );
}
