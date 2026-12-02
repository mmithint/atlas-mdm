/**
 * What sits over the map: the pin and hazard-zone popovers, the legend and the Layers panel.
 */
import clsx from 'clsx';
import { Check, ChevronDown, ChevronRight, Copy, ShieldAlert, X } from 'lucide-react';
import { useState } from 'react';

import { hrefFor } from '@/app/router';
import { badge, button } from '@/components/ui';
import { formatUtc } from '@/lib/format';

import { BAND_ORDER, BANDS, GLYPH_LABEL, HAZARD_LABEL, facilityPath, formatRadius, unitName, type Glyph, type MapUnit } from './map-model';
import { glyphSvg, pinMarkup } from './map-pins';
import type { HazardZone } from './map-types';

const close = 'inline-flex h-700 w-700 shrink-0 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-hover-overlay hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring';

/** A pin's mark, as an inline image (legend, rows). */
export function PinIcon({ unit, band, glyph, size = 1 }: { unit?: MapUnit; band?: MapUnit['band']; glyph?: Glyph; size?: number }) {
  const b = unit?.band ?? band ?? 'low';
  const g = unit?.glyph ?? glyph ?? 'heater';
  return (
    <span
      aria-hidden="true"
      className="eqmap-pin pointer-events-none inline-block shrink-0"
      style={{ transform: `scale(${size})`, transformOrigin: 'center', filter: 'none' }}
      dangerouslySetInnerHTML={{ __html: pinMarkup(b, g) }}
    />
  );
}

/* ---- pin popover ---------------------------------------------------------------------------------------------- */

export function UnitPopover({ unit, onClose }: { unit: MapUnit; onClose: () => void }) {
  const [copied, setCopied] = useState(false);
  const r = unit.row;
  const loc = unit.loc;
  const pct = unit.pct === null ? null : Math.round(unit.pct);
  const path = facilityPath(loc);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(r.equipmentNumber ?? String(unit.id));
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      setCopied(false);
    }
  };

  return (
    <div role="dialog" aria-label={unitName(unit)} className="max-h-[calc(100cqh-4.5rem)] w-[19.5rem] overflow-y-auto text-300 text-foreground">
      <div className="flex items-start gap-200 border-b border-border px-400 pb-300 pt-400">
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-200">
            <span className="id-plate">{r.equipmentNumber ?? unit.id}</span>
            {r.equipmentTagNumber ? <span className="text-300 font-semibold">{r.equipmentTagNumber}</span> : null}
          </div>
          {path.length > 0 ? (
            <p className="mt-200 flex flex-wrap items-center gap-x-100 text-200 text-muted-foreground">
              {path.map((p, i) => (
                <span key={p} className="inline-flex items-center gap-100">
                  {i > 0 ? <ChevronRight aria-hidden="true" className="icon-size-100" /> : null}
                  {p}
                </span>
              ))}
            </p>
          ) : null}
        </div>
        <button type="button" className={close} aria-label="Close" onClick={onClose}>
          <X aria-hidden="true" className="icon-size-200" />
        </button>
      </div>

      <div className="space-y-400 px-400 py-400">
        <dl className="grid grid-cols-2 gap-x-400 gap-y-100">
          <dt className="text-200 text-muted-foreground">Class</dt>
          <dt className="text-200 text-muted-foreground">Manufacturer</dt>
          <dd className="truncate">{r.equipClass ?? '—'}</dd>
          <dd className="truncate" title={r.manufacturer ?? undefined}>
            {r.manufacturer ?? '—'}
          </dd>
        </dl>

        <div>
          <div className="flex items-baseline justify-between gap-200">
            <span className="text-200 font-semibold">Verification</span>
            <span className="text-300 font-semibold tabular-nums">{pct === null ? '—' : `${pct}%`}</span>
          </div>
          <div className="mt-100 h-[6px] overflow-hidden rounded-full bg-muted" aria-hidden="true">
            <div className="h-full rounded-full transition-[width] duration-200" style={{ width: `${pct ?? 0}%`, background: `var(${BANDS[unit.band].token})` }} />
          </div>
          <p className="mt-100 text-200 text-muted-foreground">
            {loc ? `${loc.keyFieldsVerified} of ${loc.keyFieldsTotal} key fields verified` : 'Key fields not available'}
          </p>
          <p className="text-200 text-muted-foreground">
            {loc?.lastVerifiedAtUtc ? `Last verified ${formatUtc(loc.lastVerifiedAtUtc)}${loc.lastVerifiedBy ? ` by ${loc.lastVerifiedBy}` : ''}` : 'Not verified in the field yet'}
          </p>
        </div>

        <div className="flex gap-300">
          <a className="flex-1 rounded-md border border-border px-300 py-200 hover:bg-hover-overlay" href={hrefFor(`/equipment/${unit.id}`, { tab: 'requests' })}>
            <span className="block text-400 font-semibold tabular-nums">{r.openRequestCount}</span>
            <span className="text-200 text-muted-foreground">Open requests</span>
          </a>
          <a className="flex-1 rounded-md border border-border px-300 py-200 hover:bg-hover-overlay" href={hrefFor(`/equipment/${unit.id}`, { tab: 'rules' })}>
            <span className={clsx('block text-400 font-semibold tabular-nums', (r.invalidRuleCount ?? 0) > 0 && 'text-danger-text')}>{r.invalidRuleCount ?? 0}</span>
            <span className="text-200 text-muted-foreground">Rule breaks</span>
          </a>
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-200 border-t border-border px-400 py-300">
        <a className={button.primary} href={hrefFor(`/equipment/${unit.id}`)}>
          Open record
        </a>
        <a className={button.secondary} href={hrefFor('/field', { equipment: unit.id })}>
          Verify in field
        </a>
        <button type="button" className={`${button.ghost} ml-auto px-200`} onClick={() => void copy()} aria-label={copied ? 'ID copied' : 'Copy ID'} title="Copy ID">
          {copied ? <Check aria-hidden="true" className="icon-size-200" /> : <Copy aria-hidden="true" className="icon-size-200" />}
          <span aria-live="polite">{copied ? 'Copied' : 'Copy ID'}</span>
        </button>
      </div>
    </div>
  );
}

/* ---- hazard zone popover -------------------------------------------------------------------------------------- */

export function ZonePopover({ zone, inside, onPick, onClose }: { zone: HazardZone; inside: readonly MapUnit[]; onPick: (id: number) => void; onClose: () => void }) {
  return (
    <div role="dialog" aria-label={`${HAZARD_LABEL[zone.kind]} zone, ${zone.name}`} className="max-h-[calc(100cqh-4.5rem)] w-[18rem] overflow-y-auto text-300 text-foreground">
      <div className="flex items-start gap-200 border-b border-border px-400 pb-300 pt-400">
        <span className="mt-[2px] flex h-700 w-700 shrink-0 items-center justify-center rounded-md bg-danger-bg text-danger-text">
          <ShieldAlert aria-hidden="true" className="icon-size-200" />
        </span>
        <div className="min-w-0 flex-1">
          <p className="font-semibold">{HAZARD_LABEL[zone.kind]} zone</p>
          <p className="text-200 text-muted-foreground">{zone.name}</p>
        </div>
        <button type="button" className={close} aria-label="Close" onClick={onClose}>
          <X aria-hidden="true" className="icon-size-200" />
        </button>
      </div>
      <dl className="grid grid-cols-[auto_1fr] gap-x-400 gap-y-200 px-400 py-300">
        <dt className="text-200 text-muted-foreground">Radius</dt>
        <dd className="tabular-nums">{formatRadius(zone.radiusM)}</dd>
        <dt className="text-200 text-muted-foreground">Permit</dt>
        <dd>
          <span className="id-plate">{zone.permitRef}</span>
          <span className="mt-100 block text-200 text-muted-foreground">{zone.permitTitle}</span>
        </dd>
      </dl>
      <div className="border-t border-border px-400 py-300">
        <p className="text-200 font-semibold">{inside.length === 1 ? '1 heater inside' : `${inside.length} heaters inside`}</p>
        {inside.length > 0 ? (
          <ul className="mt-200 max-h-[9rem] space-y-100 overflow-auto">
            {inside.map((u) => (
              <li key={u.id}>
                <button type="button" className="flex w-full items-center justify-between gap-200 rounded-md px-200 py-100 text-left hover:bg-hover-overlay" onClick={() => onPick(u.id)}>
                  <span className="id-plate">{u.row.equipmentNumber}</span>
                  <span className="text-200 tabular-nums text-muted-foreground">{u.pct === null ? '—' : `${Math.round(u.pct)}%`}</span>
                </button>
              </li>
            ))}
          </ul>
        ) : null}
      </div>
    </div>
  );
}

/* ---- legend --------------------------------------------------------------------------------------------------- */

export function Legend() {
  const [open, setOpen] = useState(true);
  return (
    <div className="pointer-events-auto rounded-lg border border-border bg-card/95 text-200 shadow-sm backdrop-blur-sm">
      <button
        type="button"
        className="flex w-full items-center justify-between gap-300 rounded-lg px-300 py-200 font-semibold hover:bg-hover-overlay focus-visible:outline-2 focus-visible:outline-ring"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
      >
        Legend
        <ChevronDown aria-hidden="true" className={clsx('icon-size-200 transition-transform duration-200', !open && '-rotate-90')} />
      </button>
      {open ? (
        <div className="space-y-300 border-t border-border px-300 pb-300 pt-200">
          <div>
            <p className="mb-100 text-muted-foreground">Verification</p>
            <ul className="space-y-100">
              {BAND_ORDER.map((b) => (
                <li key={b} className="flex items-center gap-200">
                  <span className="flex h-[22px] w-[22px] items-center justify-center">
                    <PinIcon band={b} size={0.6} />
                  </span>
                  {BANDS[b].range}
                </li>
              ))}
            </ul>
          </div>
          <div>
            <p className="mb-100 text-muted-foreground">Class</p>
            <ul className="space-y-100">
              {(Object.keys(GLYPH_LABEL) as Glyph[]).map((g) => (
                <li key={g} className="flex items-center gap-200">
                  <span className="flex h-[22px] w-[22px] items-center justify-center rounded-full bg-muted-foreground text-card" dangerouslySetInnerHTML={{ __html: glyphSvg(g, 13) }} />
                  {GLYPH_LABEL[g]}
                </li>
              ))}
            </ul>
          </div>
        </div>
      ) : null}
    </div>
  );
}

/* ---- layers panel --------------------------------------------------------------------------------------------- */

export interface LayerState {
  unverified: boolean;
  hazards: boolean;
}

function Switch({ on, disabled, label, onChange }: { on: boolean; disabled?: boolean; label: string; onChange?: (on: boolean) => void }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={on}
      aria-label={label}
      disabled={disabled}
      onClick={() => onChange?.(!on)}
      className={clsx(
        'relative inline-flex h-[20px] w-[34px] shrink-0 items-center rounded-full transition-colors duration-200 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-not-allowed',
        on ? 'bg-primary' : 'bg-border-control/40',
        disabled && 'opacity-50'
      )}
    >
      <span className={clsx('inline-block h-[16px] w-[16px] rounded-full bg-white shadow-sm transition-transform duration-200', on ? 'translate-x-[16px]' : 'translate-x-[2px]')} />
    </button>
  );
}

export function LayersPanel({
  layers,
  unverifiedCount,
  hazardCount,
  unverifiedPaused,
  onChange,
  onClose,
}: {
  layers: LayerState;
  unverifiedCount: number;
  hazardCount: number;
  /** "Fully verified" is chosen in the stats cards or the Filter panel, so hiding verified heaters would show nothing. */
  unverifiedPaused: boolean;
  onChange: (next: LayerState) => void;
  onClose: () => void;
}) {
  const rows = [
    {
      id: 'unverified',
      name: 'Unverified equipment',
      description: unverifiedPaused ? 'Paused while Fully verified is chosen.' : 'Only heaters under 100%, with a heat overlay when zoomed out.',
      swatch: <span className="h-[12px] w-[12px] rounded-full" style={{ background: 'linear-gradient(135deg, var(--color-warning-solid), var(--color-danger-solid))' }} />,
      count: unverifiedCount,
      on: layers.unverified && !unverifiedPaused,
      disabled: unverifiedPaused,
      set: (on: boolean) => onChange({ ...layers, unverified: on }),
    },
    {
      id: 'hazards',
      name: 'Hazard zones',
      description: 'H2S, high pressure and hot work areas with their permit.',
      swatch: (
        <span
          className="h-[12px] w-[12px] rounded-sm border border-danger-solid"
          style={{ backgroundImage: 'repeating-linear-gradient(135deg, var(--color-danger-solid) 0 1.5px, transparent 1.5px 4px)' }}
        />
      ),
      count: hazardCount,
      on: layers.hazards,
      disabled: false,
      set: (on: boolean) => onChange({ ...layers, hazards: on }),
    },
  ];
  return (
    <div role="dialog" aria-label="Map layers" className="pointer-events-auto w-[20rem] rounded-lg border border-border bg-card shadow-lg">
      <div className="flex items-center justify-between border-b border-border px-400 py-300">
        <p className="text-300 font-semibold">Layers</p>
        <button type="button" className={close} aria-label="Close layers" onClick={onClose}>
          <X aria-hidden="true" className="icon-size-200" />
        </button>
      </div>
      <ul className="divide-y divide-border">
        {rows.map((r) => (
          <li key={r.id} className="flex items-start gap-300 px-400 py-300">
            <span className="mt-[3px] flex">{r.swatch}</span>
            <div className="min-w-0 flex-1">
              <p className="flex items-center gap-200 text-300 font-medium">
                {r.name}
                <span className={badge.neutral}>{r.count}</span>
              </p>
              <p className="text-200 text-muted-foreground">{r.description}</p>
            </div>
            <Switch on={r.on} disabled={r.disabled} label={r.name} onChange={r.set} />
          </li>
        ))}
        <li className="flex items-start gap-300 px-400 py-300 opacity-70">
          <span className="mt-[3px] h-[12px] w-[12px] rounded-full border border-dashed border-muted-foreground" />
          <div className="min-w-0 flex-1">
            <p className="flex flex-wrap items-center gap-200 text-300 font-medium">
              Lone workers and geofences
              <span className={badge.info}>Vision · 3 yr</span>
            </p>
            <p className="text-200 text-muted-foreground">Live positions of people working alone, with alerts when they leave a site.</p>
          </div>
          <Switch on={false} disabled label="Lone workers and geofences, not available yet" />
        </li>
      </ul>
    </div>
  );
}

