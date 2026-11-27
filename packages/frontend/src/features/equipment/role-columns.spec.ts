import { describe, expect, it } from 'vitest';

import { COLUMNS } from './columns';
import { roleColumns, viewColumn } from './role-columns';

describe('viewColumn', () => {
  it('turns a screen column into the view column name', () => {
    expect(viewColumn('equipmentTagNumber')).toBe('equipment_tag_number');
    expect(viewColumn('manufacturer')).toBe('manufacturer');
  });
});

describe('roleColumns (SRCH-10)', () => {
  it('is null when nothing usable is mapped, so the standard columns apply', () => {
    expect(roleColumns([])).toBeNull();
    expect(roleColumns([{ columnKey: 'no_such_column', position: 1 }])).toBeNull();
  });

  it('orders by position, and breaks ties by the page standard order', () => {
    const tag = COLUMNS.findIndex((c) => c.column === 'equipmentTagNumber');
    const maker = COLUMNS.findIndex((c) => c.column === 'manufacturer');
    expect(tag).toBeLessThan(maker);
    expect(
      roleColumns([
        { columnKey: 'model_number', position: 2 },
        { columnKey: 'manufacturer', position: 1 },
        { columnKey: 'equipment_tag_number', position: 1 },
      ])
    ).toEqual(['equipmentTagNumber', 'manufacturer', 'modelNumber']);
  });
});
