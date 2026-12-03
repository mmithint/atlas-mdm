/**
 * What the equipment search can look for and show (screen S-4).
 * The names are the properties of one search row: the camelCase names of the columns of the view
 * app.vw_equipment_search (MIG-3, version 2), as the function `searchEquipment` returns them
 * (packages/functions/src/equipment.ts, `EquipmentSearchRow`).
 */

/** Every column the search list reads, in the view's order. */
export const SEARCH_SELECT = [
  'atlasEquipmentId',
  'equipmentNumber',
  'equipmentNumberText',
  'equipmentDescription',
  'equipmentTagNumber',
  'functionalLocation',
  'atlasFlocId',
  'flocDescription',
  'parentFunctionalLocation',
  'primaryEquipClass',
  'classCount',
  'classType',
  'objectType',
  'primaryFlocClass',
  'manufacturer',
  'modelNumber',
  'manufacturerSerialNumber',
  'equipmentUserStatus',
  'userStatusPrimary',
  'profitCenterName',
  'plannerGroup',
  'planningPlant',
  'criticality',
  'recordOrigin',
  'sapSyncStatus',
  'isDeleted',
  'isInactive',
  'inHeaterPopulation',
  'populationSubgroup',
  'firedUnfired',
  'heatDuty',
  'openRequestCount',
  'pendingSapCount',
  'invalidRuleCount',
  'verificationPct',
  'rebuiltAtUtc',
] as const;

export type SearchColumn = (typeof SEARCH_SELECT)[number];

/** How a cell is drawn. */
export type CellKind =
  | 'tag' // identifier plate that links to the equipment (the Tech ID, and the equipment number)
  | 'plate' // identifier plate
  | 'facility' // identifier plate that links to the facility drill-down
  | 'text'
  | 'status' // a short code shown as text; not filterable
  | 'decimal'
  | 'percent'
  | 'count'
  | 'date';

export interface ColumnDef {
  column: SearchColumn;
  label: string;
  kind: CellKind;
  defaultVisible: boolean;
}

export const COLUMNS: readonly ColumnDef[] = [
  // shown by default
  { column: 'equipmentTagNumber', label: 'Tech ID', kind: 'tag', defaultVisible: true },
  { column: 'manufacturerSerialNumber', label: 'Serial number', kind: 'plate', defaultVisible: true },
  { column: 'equipmentNumberText', label: 'Equipment no.', kind: 'tag', defaultVisible: true },
  { column: 'functionalLocation', label: 'FLOC', kind: 'plate', defaultVisible: false },
  { column: 'parentFunctionalLocation', label: 'Facility', kind: 'facility', defaultVisible: true },
  { column: 'manufacturer', label: 'Manufacturer', kind: 'text', defaultVisible: true },
  { column: 'primaryEquipClass', label: 'Class', kind: 'text', defaultVisible: true },
  { column: 'profitCenterName', label: 'Profit centre', kind: 'text', defaultVisible: true },
  { column: 'sapSyncStatus', label: 'SAP status', kind: 'status', defaultVisible: true },
  { column: 'openRequestCount', label: 'Open requests', kind: 'count', defaultVisible: true },
  { column: 'verificationPct', label: 'Verified', kind: 'percent', defaultVisible: true },
  // available from the column chooser
  { column: 'equipmentDescription', label: 'Description', kind: 'text', defaultVisible: false },
  { column: 'flocDescription', label: 'FLOC description', kind: 'text', defaultVisible: false },
  { column: 'modelNumber', label: 'Model', kind: 'text', defaultVisible: false },
  { column: 'firedUnfired', label: 'Fired / unfired', kind: 'text', defaultVisible: false },
  { column: 'heatDuty', label: 'Heat duty (MMBTU/hr)', kind: 'decimal', defaultVisible: false },
  { column: 'classType', label: 'Class type', kind: 'text', defaultVisible: false },
  { column: 'objectType', label: 'Object type', kind: 'text', defaultVisible: false },
  { column: 'primaryFlocClass', label: 'FLOC class', kind: 'text', defaultVisible: false },
  { column: 'equipmentUserStatus', label: 'User status', kind: 'text', defaultVisible: false },
  { column: 'userStatusPrimary', label: 'Status code', kind: 'text', defaultVisible: false },
  { column: 'plannerGroup', label: 'Planner group', kind: 'text', defaultVisible: false },
  { column: 'planningPlant', label: 'Planning plant', kind: 'text', defaultVisible: false },
  { column: 'criticality', label: 'Criticality', kind: 'text', defaultVisible: false },
  { column: 'populationSubgroup', label: 'Heater subgroup', kind: 'status', defaultVisible: false },
  { column: 'classCount', label: 'Class count', kind: 'count', defaultVisible: false },
  { column: 'pendingSapCount', label: 'Waiting for SAP', kind: 'count', defaultVisible: false },
  { column: 'invalidRuleCount', label: 'Invalid rules', kind: 'count', defaultVisible: false },
  { column: 'rebuiltAtUtc', label: 'Rebuilt', kind: 'date', defaultVisible: false },
];

export const DEFAULT_COLUMNS: readonly SearchColumn[] = COLUMNS.filter((c) => c.defaultVisible).map((c) => c.column);

/**
 * The columns that get a filter box under their header (CR-1, 19 Nov): the text columns. The procedure
 * `app.usp_equipment_search` holds the same list (`@filter_cols`) and the function `FILTER_COLUMNS`; a unit test
 * (`search-model.spec.ts`) compares them. In the order of `COLUMNS`, which is also the order filters take in the address.
 */
const TEXT_KINDS: readonly CellKind[] = ['tag', 'plate', 'facility', 'text'];
export const FILTER_COLUMNS: readonly SearchColumn[] = COLUMNS.filter((c) => TEXT_KINDS.includes(c.kind)).map((c) => c.column);

export const isFilterColumn = (value: string): value is SearchColumn => (FILTER_COLUMNS as readonly string[]).includes(value);

/** The longest text a filter box takes: the function and the procedure refuse more. */
export const MAX_FILTER_TEXT = 100;

export const labelOf = (column: SearchColumn): string => COLUMNS.find((c) => c.column === column)?.label ?? column;

/**
 * The function `searchEquipment` still names ONE search column and ONE text (the closest-match mode, which the screen
 * does not use). The screen sends this column with an empty text, and the boxes travel in `filtersJson`.
 */
export const UNUSED_SEARCH_COLUMN: SearchColumn = 'equipmentTagNumber';

/** Which equipment the list holds (D-34): the heater population (default) or all ORCM equipment (needs a filter). */
export type Population = 'POV_HEATER' | 'ALL';
export const DEFAULT_POPULATION: Population = 'POV_HEATER';

/** Rows per page offered on the screen. */
export const PAGE_SIZES: readonly number[] = [25, 50, 100];
export const DEFAULT_PAGE_SIZE = 50;

/** The column a list is ordered by when nothing else is chosen: unique and never blank. */
export const DEFAULT_SORT: SearchColumn = 'equipmentNumber';
