/** A search column's name in app.vw_equipment_search (snake_case) from its screen name (camelCase). Used by the Admin screen's Search columns tab. */
export const viewColumn = (column: string): string => column.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);
