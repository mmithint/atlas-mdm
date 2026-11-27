/**
 * The rules of the S-5 request form that the browser can know, as plain functions so they can be tested alone.
 *
 * These are HINTS to save a round trip. The server decides: `app.usp_request_create` accepts only a target code that is in
 * the object's list at that moment and checks the value with `app.fn_value_check`; its refusal text is shown in the
 * dialog. Where a hint copies a server rule it copies it exactly, so the form is never stricter than the server.
 *
 * MIG-3 (version 2): the form offers TARGETS (03 section 4.2): the catalogued fields (F), header columns of the data
 * engineer's field map (H), characteristics of the object's classes (C), classes to add (K, or the catalogued
 * "Add ... class" field) and, since MIG-9 (D-75), classes to replace (R:<assigned class>, REPLACE_CLASS: the value is the
 * new class, picked from the classes of the same class type not yet assigned). The list, the current values, the drop-down values and who may not ask for what come from the
 * server (`getRequestFormOptions`).
 */
import { isBlank } from '@/lib/format';

import type { CreateArguments, EntityRef, TargetOption, TargetValue } from './change-request-api';

/** The longest reason the request procedure accepts (`app.change_request.reason` is nvarchar(400)). */
export const REASON_MAX = 400;

/** The approval route of a catalogued field (app.vw_field_ownership). */
export interface OwnershipInput {
  fieldCode?: string | null;
  responsibleRole?: string | null;
  accountableRole?: string | null;
}

/** Where the dialog groups a target. */
export type TargetGroup = 'FIELDS' | 'CHARACTERISTICS' | 'CLASSES';

/** One target as the dialog and the row buttons need it. */
export interface TargetChoice {
  targetCode: string;
  label: string;
  group: TargetGroup;
  fieldCode: string | null;
  /** The data engineer's table and column the target names (MIG-7: sent to the advisory rule check). */
  targetTable: string | null;
  columnName: string | null;
  className: string | null;
  characteristicName: string | null;
  /** SET, ADD_CLASS or REPLACE_CLASS. */
  changeAction: string;
  /** TEXT, CODE, DECIMAL, INTEGER, DATE or CLASS. */
  dataType: string;
  maxLength: number | null;
  decimals: number | null;
  unit: string | null;
  /** True for a drop-down: the value must be one of `values`. */
  valuesFromList: boolean;
  /** The golden value now, sent to the server as "the value I saw" (blank = none). */
  current: string | null;
  isKeyField: boolean;
  responsibleRole: string | null;
  accountableRole: string | null;
  /** Why this person cannot request it (admin-only), or null when they can. */
  unavailableReason: string | null;
}

const isClassChange = (changeAction: string): boolean => changeAction === 'ADD_CLASS' || changeAction === 'REPLACE_CLASS';

const groupOf = (t: TargetOption): TargetGroup =>
  isClassChange(t.changeAction) ? 'CLASSES' : t.characteristicName !== null ? 'CHARACTERISTICS' : 'FIELDS';

/** One choice per target the server offered, in the server's order, with the route of a catalogued field. */
export function buildTargetChoices(targets: readonly TargetOption[], ownership: readonly OwnershipInput[]): TargetChoice[] {
  const ownerByCode = new Map<string, OwnershipInput>();
  for (const o of ownership) if (o.fieldCode) ownerByCode.set(o.fieldCode, o);
  return targets.map((t): TargetChoice => {
    const owner = t.fieldCode ? ownerByCode.get(t.fieldCode) : undefined;
    return {
      targetCode: t.targetCode,
      label: t.label || t.targetCode,
      group: groupOf(t),
      fieldCode: t.fieldCode,
      targetTable: t.targetTable || null,
      columnName: t.columnName,
      className: t.className,
      characteristicName: t.characteristicName,
      changeAction: t.changeAction,
      dataType: t.dataType,
      maxLength: t.maxLength,
      decimals: t.decimals,
      unit: t.unit,
      valuesFromList: t.listSource !== 'NONE',
      current: isBlank(t.currentValue) ? null : t.currentValue,
      isKeyField: t.isKeyField,
      responsibleRole: owner?.responsibleRole ?? null,
      accountableRole: owner?.accountableRole ?? null,
      unavailableReason: t.isBlocked ? t.blockedReason?.trim() || 'Only an admin may ask to change this by hand.' : null,
    };
  });
}

/** What is known about the person and the form options when a "request change" button is drawn. */
export interface AccessInput {
  person: 'loading' | 'unavailable' | 'not-registered' | 'registered';
  options: { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; canSubmit: boolean };
}

/** Why no change request can be started at all right now (shown as the buttons' title), or null when one can. */
export function submitBlockReason({ person, options }: AccessInput): string | null {
  if (person === 'loading') return 'Checking who you are…';
  if (person === 'unavailable') return 'Your roles could not be loaded, so change requests are switched off.';
  if (person === 'not-registered') return 'Your sign-in is not linked to a person yet. Ask an admin to link it.';
  if (options.status === 'loading') return 'Checking what you may request…';
  if (options.status === 'error') return `What you may request could not be loaded: ${options.message}`;
  if (!options.canSubmit) return 'You are not allowed to submit change requests.';
  return null;
}

/** The drop-down values of one target in the server's order. */
export function valuesFor(all: readonly TargetValue[], targetCode: string): TargetValue[] {
  return all.filter((v) => v.targetCode === targetCode).sort((a, b) => a.order - b.order || a.value.localeCompare(b.value));
}

const trimmed = (v: string | null | undefined): string => (v ?? '').trim();
const isNumeric = (t: TargetChoice): boolean => t.dataType === 'DECIMAL' || t.dataType === 'INTEGER';

/** Digits with at most one decimal point and an optional leading minus (what the server accepts for a number). */
function isPlainNumber(value: string): boolean {
  return /^-?[0-9]*\.?[0-9]*$/.test(value) && /[0-9]/.test(value);
}

/**
 * True when the proposed value is the one already there. Text is compared exactly (codes go to SAP as typed); a number
 * compares as a number, so `2.5` equals `2.50`. A class addition is never "the same".
 */
export function sameValue(target: TargetChoice, proposed: string): boolean {
  if (target.changeAction === 'ADD_CLASS') return false;
  const a = trimmed(target.current);
  const b = trimmed(proposed);
  if (isNumeric(target) && a !== '' && b !== '' && isPlainNumber(a) && isPlainNumber(b)) return Number(a) === Number(b);
  return a === b;
}

/** Why the typed value obviously cannot be accepted, or null. Mirrors `app.fn_value_check`. Blank is not a problem here. */
export function valueProblem(target: TargetChoice, value: string, allowed: readonly string[]): string | null {
  const v = trimmed(value);
  if (v === '') return null;
  if (target.maxLength !== null && v.length > target.maxLength) {
    return `Too long: ${v.length} of ${target.maxLength} characters (the length of the field).`;
  }
  if (target.dataType === 'DECIMAL') {
    const decimals = v.includes('.') ? v.slice(v.indexOf('.') + 1).length : 0;
    const most = target.decimals ?? 4;
    if (!isPlainNumber(v) || (v.match(/\./g) ?? []).length > 1) return 'Enter a number: digits, one decimal point, an optional minus sign.';
    if (decimals > most) return `At most ${most} decimals.`;
  }
  if (target.dataType === 'INTEGER' && !/^-?[0-9]+$/.test(v)) return 'Enter a whole number.';
  if (target.dataType === 'DATE' && !/^[12][0-9]{3}-[01][0-9]-[0-3][0-9]$/.test(v)) return 'Enter a date as yyyy-mm-dd.';
  if (target.valuesFromList && !allowed.includes(v)) return 'Choose one of the allowed values.';
  return null;
}

/** A short line under the value box saying what is expected. */
export function valueHint(target: TargetChoice): string {
  if (target.changeAction === 'ADD_CLASS') return 'Choose the class to add.';
  if (target.changeAction === 'REPLACE_CLASS') return `Choose the class that replaces ${target.current ?? target.className ?? 'this class'}.`;
  if (target.valuesFromList) return 'Choose one of the allowed values.';
  if (target.dataType === 'DECIMAL') return `A number${target.unit ? ` in ${target.unit}` : ''}, at most ${target.decimals ?? 4} decimals.`;
  if (target.dataType === 'INTEGER') return 'A whole number.';
  if (target.dataType === 'DATE') return 'A date written yyyy-mm-dd.';
  if (target.maxLength !== null) return `Up to ${target.maxLength} characters.`;
  return 'Type the new value.';
}

/** True when the form may be submitted. */
export function canSubmit(target: TargetChoice | null, value: string, reason: string, allowed: readonly string[]): boolean {
  if (target === null || target.unavailableReason !== null) return false;
  if (trimmed(value) === '' || valueProblem(target, value, allowed) !== null) return false;
  if (sameValue(target, value)) return false;
  const why = trimmed(reason);
  return why !== '' && why.length <= REASON_MAX;
}

/**
 * The arguments of `createChangeRequest` for a request raised by hand on the desktop (source MANUAL): the object by its
 * ATLAS id and the target by its code. The old value is the golden value the person saw (none for a class addition).
 */
export function buildCreateArguments(entity: EntityRef, target: TargetChoice, value: string, reason: string): CreateArguments {
  return {
    source: 'MANUAL',
    entityType: entity.entityType,
    atlasEntityId: entity.atlasEntityId,
    targetCode: target.targetCode,
    oldValue: target.changeAction === 'ADD_CLASS' ? '' : (target.current ?? ''),
    newValue: trimmed(value),
    reason: trimmed(reason),
    comment: '',
    evidenceJson: '',
  };
}

/**
 * The change as the advisory rule check takes it (MIG-7; handoff 5.3 validate: entity_type, atlas_entity_id,
 * target_table, column_name, class_name, characteristic_name, change_action, new_value), as a JSON list of one.
 */
export function validationChanges(entity: EntityRef, target: TargetChoice, value: string): string {
  return JSON.stringify([
    {
      entity_type: entity.entityType,
      atlas_entity_id: entity.atlasEntityId,
      target_table: target.targetTable,
      column_name: target.columnName,
      class_name: target.className,
      characteristic_name: target.characteristicName,
      change_action: target.changeAction,
      new_value: trimmed(value),
    },
  ]);
}
