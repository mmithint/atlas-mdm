/**
 * Turns the reads of the detail screen (S-5) into the rows it draws, as plain functions so they can be tested alone.
 *
 * MIG-3 (version 2): the fields a person can see and request are the TARGETS the server lists for this one object
 * (`getRequestFormOptions`, app.fn_request_targets): catalogued fields, header columns, characteristics, classes. The
 * characteristics table comes from the detail read (every definition of the object's classes, with the value or none,
 * and the values without a SAP definition); each line links to the target that changes it, when the server offers one.
 */
import { formatDecimal, isBlank } from '@/lib/format';

import type { TargetChoice } from './request-dialog-model';

/** A value as shown: numbers without trailing zeros, text as it is, blanks stay null. */
export function displayValue(value: string | null | undefined, dataType: string | null | undefined): string | null {
  if (isBlank(value)) return null;
  const text = String(value);
  return dataType === 'DECIMAL' || dataType === 'NUM' ? formatDecimal(text) : text;
}

/** The FIELDS targets for the fields table: key fields first, then the others, each in the server's order. */
export function fieldLines(choices: readonly TargetChoice[]): { key: TargetChoice[]; additional: TargetChoice[] } {
  const fields = choices.filter((c) => c.group === 'FIELDS');
  return { key: fields.filter((c) => c.isKeyField), additional: fields.filter((c) => !c.isKeyField) };
}

/** One characteristic of the detail read (usp_equipment_detail set 4 / usp_floc_detail set 3). */
export interface CharacteristicInput {
  className: string;
  characteristic: string;
  description: string | null;
  dataType: string | null;
  unit: string | null;
  currentValue: string | null;
  sapSyncStatus: string | null;
  hasDefinition: boolean;
}

export interface CharacteristicLine {
  className: string;
  characteristic: string;
  label: string;
  value: string | null;
  unit: string | null;
  sapSyncStatus: string | null;
  /** False: no SAP definition (ATLAS-only, H-02). */
  hasDefinition: boolean;
  /** The target that changes this value (C:<class>:<char>, or the catalogued field that names it); null when none. */
  targetCode: string | null;
}

/** The characteristics with the target that changes each one, sorted by class then characteristic. */
export function characteristicLines(chars: readonly CharacteristicInput[], choices: readonly TargetChoice[]): CharacteristicLine[] {
  const byCode = new Map(choices.map((c) => [c.targetCode, c]));
  return chars
    .map((c): CharacteristicLine => {
      const named = byCode.get(`C:${c.className}:${c.characteristic}`) ?? byCode.get(`C:*:${c.characteristic}`);
      const catalogued = choices.find((t) => t.group === 'CHARACTERISTICS' && t.fieldCode !== null && t.characteristicName === c.characteristic);
      return {
        className: c.className,
        characteristic: c.characteristic,
        label: c.description || c.characteristic,
        value: displayValue(c.currentValue, c.dataType),
        unit: c.unit,
        sapSyncStatus: c.sapSyncStatus,
        hasDefinition: c.hasDefinition,
        targetCode: (named ?? catalogued)?.targetCode ?? null,
      };
    })
    .sort((a, b) => a.className.localeCompare(b.className) || a.label.localeCompare(b.label));
}
