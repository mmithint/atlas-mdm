/**
 * The ways into Map view from other pages: the record's Location card and Home's "Unverified near me" card.
 * Both load the map read on their own and say plainly when there is no location.
 */
import { ArrowRight, MapPinOff } from 'lucide-react';
import { lazy, Suspense } from 'react';

import { hrefFor } from '@/app/router';
import { useLoad } from '@/hooks/use-load';

import { fetchEquipmentMap } from './map-api';
import { bandOf, glyphOf, milesBetween, type Band } from './map-model';

const MiniMap = lazy(() => import('./mini-map.component').then((m) => ({ default: m.MiniMap })));

const skeleton = <div aria-hidden="true" className="eqmap-skeleton relative h-full w-full overflow-hidden" />;

/** Record › Location: a still map of the unit and "View on map" (Map view, zoomed to it, popover open). */
export function LocationThumb({ equipmentId, equipClass }: { equipmentId: number; equipClass: string | null }) {
  const data = useLoad('equipment-map', fetchEquipmentMap);
  if (data.status === 'error') return null;
  const loc = data.status === 'ready' ? data.data.locations.find((l) => l.equipmentId === equipmentId) : undefined;
  const at: [number, number] | null = loc && loc.latitude !== null && loc.longitude !== null ? [loc.longitude, loc.latitude] : null;

  return (
    <div className="w-full shrink-0 overflow-hidden rounded-lg border border-border lg:w-[17rem]">
      <div className="h-[9rem] bg-muted">
        {data.status !== 'ready' ? (
          skeleton
        ) : at ? (
          <Suspense fallback={skeleton}>
            <MiniMap center={at} zoom={14} pin={{ at, band: bandOf(loc ? (loc.keyFieldsVerified / loc.keyFieldsTotal) * 100 : null), glyph: glyphOf(equipClass) }} label={`Map of this heater at ${loc?.facility ?? 'its facility'}`} />
          </Suspense>
        ) : (
          <div className="flex h-full flex-col items-center justify-center gap-100 text-200 text-muted-foreground">
            <MapPinOff aria-hidden="true" className="icon-size-300" />
            No location recorded
          </div>
        )}
      </div>
      {at ? (
        <a
          className="flex items-center justify-between gap-200 border-t border-border px-300 py-200 text-300 font-medium text-link hover:bg-hover-overlay"
          href={hrefFor('/equipment', { view: 'map', focus: equipmentId })}
        >
          View on map
          <ArrowRight aria-hidden="true" className="icon-size-200" />
        </a>
      ) : null}
    </div>
  );
}

/**
 * Home (field users): unverified heaters within 10 miles, on a small map. Opens Map view with Near me and the
 * Unverified layer on. The position here is the field user's sample position (the page does not ask for the
 * location on load); Map view asks for the real one.
 */
const HOME_POSITION: [number, number] = [-103.768, 32.199];
const NEAR_MILES = 10;

export function UnverifiedNearMeCard() {
  const data = useLoad('equipment-map', fetchEquipmentMap);
  if (data.status === 'error') return null;
  const near =
    data.status === 'ready'
      ? data.data.locations
          .filter((l) => l.latitude !== null && l.longitude !== null && l.keyFieldsVerified < l.keyFieldsTotal)
          .map((l) => ({ at: [l.longitude!, l.latitude!] as [number, number], band: bandOf((l.keyFieldsVerified / l.keyFieldsTotal) * 100) as Band }))
          .filter((d) => milesBetween(HOME_POSITION, d.at) <= NEAR_MILES)
      : [];

  return (
    <a
      href={hrefFor('/equipment', { view: 'map', near: 1 })}
      className="group block overflow-hidden rounded-lg border border-border bg-card transition-colors hover:border-primary focus:outline-none focus-visible:ring-4 focus-visible:ring-focus-ring"
    >
      <div className="h-[8.5rem] bg-muted">
        {data.status !== 'ready' ? (
          skeleton
        ) : (
          <Suspense fallback={skeleton}>
            <MiniMap center={HOME_POSITION} zoom={10.4} dots={near} me={HOME_POSITION} label={`${near.length} unverified heaters within ${NEAR_MILES} miles`} />
          </Suspense>
        )}
      </div>
      <div className="flex items-center gap-400 border-t border-border p-400">
        <span className="text-hero-800 font-semibold leading-hero-800 tabular-nums text-link">{data.status === 'ready' ? near.length : '–'}</span>
        <span className="min-w-0 flex-1">
          <span className="block text-300 font-semibold">Unverified near me</span>
          <span className="block text-200 text-muted-foreground">Heaters under 100% within {NEAR_MILES} miles</span>
        </span>
        <ArrowRight aria-hidden="true" className="icon-size-200 text-link transition-transform duration-200 group-hover:translate-x-[2px]" />
      </div>
    </a>
  );
}
