import { previewInvoke } from '@/lib/preview-invoke';

import type { EquipmentMapData } from './map-types';

/**
 * Where every heater is, the facility outlines and the hazard zones. Proposed function: answered from sample data
 * (dev-mock/demo-geo.ts) under `npm run dev:mock`. When the real function exists, call it here with the same shape.
 */
export const fetchEquipmentMap = (): Promise<EquipmentMapData> => previewInvoke('getEquipmentMap', {});
