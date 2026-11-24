/**
 * The equipment screens' reads (S-4 search, S-5 detail, the FLOC panel). Nothing here can change data.
 *
 * Read path C (D-17): the connector cannot read views (spike S7), so
 *   - the search, the equipment and its FLOC come through the functions `searchEquipment`, `getEquipmentDetail` and
 *     `getFlocDetail` (procedures app.usp_equipment_search / _detail / app.usp_floc_detail; the rules live in T-SQL);
 *   - the field catalogue, a plain table, still comes through the read-only connector `atlas_sql_db` (D-02).
 * Since MIG-3 an object is named by its ATLAS id (atlas_equipment_id / atlas_floc_id, handoff G-13).
 *
 * The row types are the functions' own output types, so a change to a function's answer shows up here as a compile
 * error. Dates arrive as ISO text.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { getRayfinClient } from '@/lib/rayfin-client';

import type { FieldCatalog } from '../../../../../rayfin/connectors/atlas_sql_db/schema';

import { UNUSED_SEARCH_COLUMN } from './columns';
import { needsFilter, sortOf, type ColumnFilter, type SearchCriteria } from './search-model';

type Detail = AppFunctionsSchema['getEquipmentDetail']['output'];
type Floc = AppFunctionsSchema['getFlocDetail']['output'];

export type SearchRow = AppFunctionsSchema['searchEquipment']['output']['rows'][number];
/** Since MIG-3 the equipment row of the detail is the search row (the same view). */
export type EquipmentRow = NonNullable<Detail['equipment']>;
export type InstalledAtRow = NonNullable<Detail['floc']>;
export type ClassRow = Detail['classes'][number];
export type CharacteristicRow = Detail['characteristics'][number];
export type OpenChangeRow = Detail['openChanges'][number];
export type OwnershipRow = Detail['ownership'][number];
/** One rule badge (APP-5, app.vw_equipment_rule_status). */
export type RuleStatusRow = Detail['ruleStatus'][number];
export type FlocDetailRow = NonNullable<Floc['floc']>;
export type FlocEquipmentRow = Floc['equipment'][number];
export type FlocChildRow = Floc['children'][number];
export type CatalogRow = InstanceType<typeof FieldCatalog>;

/** The most rows one function call returns; the screen's largest page. */
const PAGE_LIMIT = 100;

type SearchArguments = Parameters<Awaited<ReturnType<typeof getRayfinClient>>['functions']['searchEquipment']['invoke']>[0];

/**
 * The read functions report a failure inside their answer (`error`) instead of throwing, because the platform shows the
 * browser only "InternalError" for a thrown error (found 15 Nov). This turns `error` back into an exception.
 */
export function unwrapRead<T extends { error: string | null }>(answer: T): T {
  if (answer.error !== null) throw new Error(answer.error);
  return answer;
}

async function search(args: SearchArguments) {
  return unwrapRead(await (await getRayfinClient()).functions.searchEquipment.invoke(args));
}

export interface SortedPage {
  rows: SearchRow[];
  hasNext: boolean;
  /** Hand this to the next call to read the page after this one; null on the last page (the row offset as text). */
  endCursor: string | null;
  /** Every row that matches the filters, the facility and the population (all pages). */
  total: number;
}

/** The boxes as the function wants them: one JSON text, empty when no box holds text. */
export const filtersJsonOf = (filters: readonly ColumnFilter[]): string =>
  filters.length === 0 ? '' : JSON.stringify(filters.map((f) => ({ column: f.column, text: f.text })));

/**
 * One page of the list, ordered by a column; `cursor` is the previous page's `endCursor`. Every box that holds text is
 * one "contains" condition and all must hold (CR-1). The population is the heater population or all ORCM (D-34).
 */
export async function fetchSortedPage(c: SearchCriteria, cursor: string | null): Promise<SortedPage> {
  if (needsFilter(c)) return { rows: [], hasNext: false, endCursor: null, total: 0 };
  const { column, direction } = sortOf(c);
  const parsed = cursor === null ? 0 : Number(cursor);
  const offset = Number.isInteger(parsed) && parsed >= 0 ? parsed : 0;
  const answer = await search({
    mode: 'SORTED',
    searchColumn: UNUSED_SEARCH_COLUMN,
    searchText: '',
    facility: c.facility,
    sortColumn: column,
    sortDirection: direction,
    offset,
    pageSize: Math.min(c.pageSize, PAGE_LIMIT),
    population: c.population,
    filtersJson: filtersJsonOf(c.filters),
  });
  return {
    rows: answer.rows,
    hasNext: answer.hasMore,
    endCursor: answer.hasMore ? String(offset + answer.rows.length) : null,
    total: answer.totalMatches,
  };
}

// ---- one equipment (screen S-5) ----------------------------------------------

const CATALOG_SELECT = [
  'fieldCode',
  'label',
  'entityType',
  'dataType',
  'maxLength',
  'unit',
  'allowedValuesSource',
  'isKeyVerificationField',
  'isEditable',
  'displayGroup',
  'displayOrder',
  'isActive',
] as const;

/** The active catalogue fields in display order: the connector's one table (D-17). */
export async function fetchCatalog(): Promise<CatalogRow[]> {
  const client = await getRayfinClient();
  return client.connectors.atlas_sql_db.FieldCatalog.select(CATALOG_SELECT)
    .where({ isActive: { eq: true } })
    .orderBy({ displayOrder: 'asc' })
    .execute();
}

export interface EquipmentDetail {
  equipment: EquipmentRow;
  /** The FLOC it is installed at. */
  floc: InstalledAtRow | null;
  classes: ClassRow[];
  characteristics: CharacteristicRow[];
  /** Its requests that are not closed, with gold's SAP status. */
  openChanges: OpenChangeRow[];
  ownership: OwnershipRow[];
  /** The rules in force that apply to it, with their verdict (APP-5). */
  ruleStatus: RuleStatusRow[];
  catalog: CatalogRow[];
}

/** Everything the detail screen needs for one equipment; null when there is no such equipment. */
export async function fetchEquipment(atlasEquipmentId: number): Promise<EquipmentDetail | null> {
  const client = await getRayfinClient();
  const [detail, catalog] = await Promise.all([
    client.functions.getEquipmentDetail.invoke({ atlasEquipmentId }).then(unwrapRead),
    fetchCatalog(),
  ]);
  if (!detail.found || detail.equipment === null) return null;
  return {
    equipment: detail.equipment,
    floc: detail.floc,
    classes: detail.classes,
    characteristics: detail.characteristics,
    openChanges: detail.openChanges,
    ownership: detail.ownership,
    ruleStatus: detail.ruleStatus ?? [],
    catalog,
  };
}

export interface FlocDetail {
  floc: FlocDetailRow;
  classes: ClassRow[];
  characteristics: CharacteristicRow[];
  equipment: FlocEquipmentRow[];
  children: FlocChildRow[];
  openChanges: OpenChangeRow[];
}

/** One functional location (the FLOC panel and screen); null when there is no such FLOC. */
export async function fetchFloc(atlasFlocId: number): Promise<FlocDetail | null> {
  const client = await getRayfinClient();
  const d = unwrapRead(await client.functions.getFlocDetail.invoke({ atlasFlocId }));
  if (!d.found || d.floc === null) return null;
  return { floc: d.floc, classes: d.classes, characteristics: d.characteristics, equipment: d.equipment, children: d.children, openChanges: d.openChanges };
}
