import { beforeEach, describe, expect, it, vi } from 'vitest';

const { searchInvoke, detailInvoke, catalogExecute, catalogWhere, catalogOrderBy, catalogSelect } = vi.hoisted(() => {
  // The catalogue chain: select(columns).where(filter).orderBy(order).execute()
  const catalogExecute = vi.fn();
  const catalogOrderBy = vi.fn();
  const catalogWhere = vi.fn();
  const catalogSelect = vi.fn();
  catalogOrderBy.mockReturnValue({ execute: catalogExecute });
  catalogWhere.mockReturnValue({ orderBy: catalogOrderBy });
  catalogSelect.mockReturnValue({ where: catalogWhere });
  return { searchInvoke: vi.fn(), detailInvoke: vi.fn(), catalogExecute, catalogWhere, catalogOrderBy, catalogSelect };
});

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: {
      searchEquipment: { invoke: searchInvoke },
      getEquipmentDetail: { invoke: detailInvoke },
    },
    connectors: { atlas_sql_db: { FieldCatalog: { select: catalogSelect } } },
  }),
}));

import { fetchEquipment, fetchSortedPage, filtersJsonOf } from './equipment-api';
import { criteriaFromQuery } from './search-model';
import { equipmentDetail, searchRow } from './test-fixtures';

const criteria = (query: string) => criteriaFromQuery(new URLSearchParams(query));
const TIMING = { connectMs: 1, queryMs: 2, totalMs: 3 };

beforeEach(() => {
  searchInvoke.mockReset();
  detailInvoke.mockReset();
  catalogExecute.mockReset();
  catalogSelect.mockClear();
  catalogWhere.mockClear();
  catalogOrderBy.mockClear();
});

describe('fetchSortedPage', () => {
  it('asks the function for one page in the chosen order, from the start, with the boxes as one JSON text', async () => {
    searchInvoke.mockResolvedValue({ rows: [searchRow(1)], totalMatches: 1, hasMore: false, truncated: false, timing: TIMING, error: null });
    await fetchSortedPage(criteria('f.manufacturer=heat&f.primaryEquipClass=fired&facility=AREA-01&sort=manufacturer&dir=desc&size=25'), null);
    expect(searchInvoke).toHaveBeenCalledWith({
      mode: 'SORTED',
      searchColumn: 'equipmentTagNumber', // the older single column and text: not used by the screen, an empty text
      searchText: '',
      facility: 'AREA-01',
      sortColumn: 'manufacturer',
      sortDirection: 'desc',
      offset: 0,
      pageSize: 25,
      population: 'POV_HEATER',
      filtersJson: '[{"column":"manufacturer","text":"heat"},{"column":"primaryEquipClass","text":"fired"}]', // in the order of the columns, not of the address
    });
  });

  it('orders by equipment number when no sort is chosen', async () => {
    searchInvoke.mockResolvedValue({ rows: [], totalMatches: 0, hasMore: false, truncated: false, timing: TIMING, error: null });
    await fetchSortedPage(criteria(''), null);
    expect(searchInvoke.mock.calls[0]?.[0]).toMatchObject({ sortColumn: 'equipmentNumber', sortDirection: 'asc', searchColumn: 'equipmentTagNumber', filtersJson: '' });
  });

  it('turns "more pages" into a cursor that is the next row offset, and the last page into no cursor', async () => {
    const rows = [searchRow(1), searchRow(2), searchRow(3)];
    searchInvoke.mockResolvedValueOnce({ rows, totalMatches: 9, hasMore: true, truncated: false, timing: TIMING, error: null });
    const first = await fetchSortedPage(criteria('size=25'), null);
    expect(first).toEqual({ rows, hasNext: true, endCursor: '3', total: 9 });

    searchInvoke.mockResolvedValueOnce({ rows, totalMatches: 9, hasMore: true, truncated: false, timing: TIMING, error: null });
    const second = await fetchSortedPage(criteria('size=25'), first.endCursor);
    expect(searchInvoke.mock.calls[1]?.[0]).toMatchObject({ offset: 3 });
    expect(second.endCursor).toBe('6');

    searchInvoke.mockResolvedValueOnce({ rows: [searchRow(7)], totalMatches: 7, hasMore: false, truncated: false, timing: TIMING, error: null });
    const last = await fetchSortedPage(criteria('size=25'), second.endCursor);
    expect(last).toMatchObject({ hasNext: false, endCursor: null });
  });

  it('starts again at the first row when the cursor is not a row offset', async () => {
    searchInvoke.mockResolvedValue({ rows: [], totalMatches: 0, hasMore: false, truncated: false, timing: TIMING, error: null });
    for (const bad of ['abc', '-5', '1.5']) {
      await fetchSortedPage(criteria(''), bad);
      expect(searchInvoke.mock.lastCall?.[0]).toMatchObject({ offset: 0 });
    }
  });

  it('lets a failure reach the screen', async () => {
    searchInvoke.mockRejectedValue(new Error('Could not read the equipment (50014): that column cannot be searched.'));
    await expect(fetchSortedPage(criteria(''), null)).rejects.toThrow(/50014/);
  });

  it('turns the function\'s own `error` text back into an exception', async () => {
    searchInvoke.mockResolvedValue({ rows: [], totalMatches: 0, hasMore: false, truncated: false, timing: TIMING, error: 'Could not read the equipment (229): permission denied.' });
    await expect(fetchSortedPage(criteria(''), null)).rejects.toThrow(/229.*permission denied/);
  });
});

describe('filtersJsonOf', () => {
  it('is empty text when no box holds text, and a JSON list of column and text otherwise', () => {
    expect(filtersJsonOf([])).toBe('');
    // quotes and backslashes survive the round trip (the procedure reads this text with OPENJSON)
    const text = 'A "B" \\ C';
    expect(filtersJsonOf([{ column: 'manufacturer', text }])).toBe('[{"column":"manufacturer","text":"A \\"B\\" \\\\ C"}]');
    expect(JSON.parse(filtersJsonOf([{ column: 'manufacturer', text }]))).toEqual([{ column: 'manufacturer', text }]);
  });
});

describe('fetchSortedPage population', () => {
  it('sends ALL when asked and does not call the server for ALL without a filter', async () => {
    searchInvoke.mockResolvedValue({ rows: [], totalMatches: 0, hasMore: false, truncated: false, timing: TIMING, error: null });
    // The address no longer yields ALL (the screen is heaters only), so ALL is built by hand: the function still handles it.
    const all = (query: string) => ({ ...criteria(query), population: 'ALL' as const });
    expect(await fetchSortedPage(all(''), null)).toEqual({ rows: [], hasNext: false, endCursor: null, total: 0 });
    expect(searchInvoke).not.toHaveBeenCalled();
    await fetchSortedPage(all('f.manufacturer=x'), null);
    expect(searchInvoke.mock.calls[0]?.[0]).toMatchObject({ population: 'ALL' });
  });
});

describe('fetchEquipment', () => {
  const d = equipmentDetail();
  const answer = {
    found: true,
    equipment: d.equipment,
    floc: d.floc,
    classes: d.classes,
    characteristics: d.characteristics,
    openChanges: d.openChanges,
    ownership: d.ownership,
    timing: TIMING,
    error: null,
  };
  const none = { found: false, equipment: null, floc: null, classes: [], characteristics: [], openChanges: [], ownership: [], timing: TIMING, error: null };

  it('puts the function answer and the catalogue together', async () => {
    detailInvoke.mockResolvedValue(answer);
    catalogExecute.mockResolvedValue(d.catalog);
    const result = await fetchEquipment(-1);
    expect(detailInvoke).toHaveBeenCalledWith({ atlasEquipmentId: -1 });
    expect(result).toEqual(d);
  });

  it('reads only the active catalogue fields, in display order, through the connector', async () => {
    detailInvoke.mockResolvedValue(answer);
    catalogExecute.mockResolvedValue([]);
    await fetchEquipment(-1);
    expect(catalogWhere).toHaveBeenCalledWith({ isActive: { eq: true } });
    expect(catalogOrderBy).toHaveBeenCalledWith({ displayOrder: 'asc' });
  });

  it('is null when there is no such equipment', async () => {
    detailInvoke.mockResolvedValue(none);
    catalogExecute.mockResolvedValue([]);
    expect(await fetchEquipment(-999999)).toBeNull();
  });

  it('turns the function\'s own error text back into an exception', async () => {
    detailInvoke.mockResolvedValue({ ...none, error: 'Could not read the equipment (229): permission denied.' });
    catalogExecute.mockResolvedValue([]);
    await expect(fetchEquipment(-1)).rejects.toThrow(/229.*permission denied/);
  });
});