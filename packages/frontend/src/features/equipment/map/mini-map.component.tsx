/**
 * A small, still globe view (no input, no flight) for the ways into Map view: the Location card of a record and the
 * "Unverified near me" card on Home. Dots for many units, one pin for a single unit, a blue dot for "you are here".
 */
import { useMemo } from 'react';

import { GlobeCanvas } from './globe-canvas';
import type { Band, Glyph, MapUnit } from './map-model';

export interface MiniMapProps {
  center: [number, number];
  zoom: number;
  /** One unit, drawn as a full pin. */
  pin?: { at: [number, number]; band: Band; glyph: Glyph } | null;
  /** Many units, drawn as small dots. */
  dots?: readonly { at: [number, number]; band: Band }[];
  me?: [number, number] | null;
  label: string;
}

export function MiniMap({ center, zoom, pin, dots, me, label }: MiniMapProps) {
  // The drawing needs only where the pin is, its band and its glyph.
  const units = useMemo(() => (pin ? [{ id: 0, at: pin.at, band: pin.band, glyph: pin.glyph, row: { equipmentNumber: null } } as unknown as MapUnit] : []), [pin]);
  return (
    <GlobeCanvas
      data={null}
      units={units}
      dots={dots}
      me={me ? { at: me, accuracyM: 400 } : null}
      still={{ center, zoom }}
      label={label}
    />
  );
}
