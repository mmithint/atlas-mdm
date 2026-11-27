/**
 * Resubmit and Provide value on the request page (REQ-07, D-76), as plain functions so each rule can be tested alone.
 *
 * Nothing here decides: `app.usp_request_resubmit` checks who may pick the request up and the value
 * (app.fn_value_check). These hints use the request dialog's own rules (`request-dialog-model`) for the request's
 * target, so the form is never stricter than the server, and they say why the button is off.
 */
import { isBlank } from '@/lib/format';

import type { TargetChoice } from '../equipment/request-dialog-model';
import { valueProblem } from '../equipment/request-dialog-model';

import type { DetailRow } from './request-api';
import type { ResultBanner } from './request-model';

export type ResubmitMode = 'RESUBMIT' | 'PROVIDE';

/** The longest value, comment and reason `app.usp_request_resubmit` accepts (nvarchar(400), nvarchar(1000), nvarchar(400)). */
export const VALUE_MAX = 400;
export const COMMENT_MAX = 1000;
export const REASON_MAX = 400;

type TargetFacts = Pick<DetailRow, 'changeAction' | 'fieldCode' | 'targetTable' | 'columnName' | 'className' | 'characteristicName' | 'oldValue'>;

/**
 * The request dialog's target code for a stored request (03 section 4.2): R:<class replaced> for a class replacement
 * (its class_name is the NEW class, its old value the class replaced), F:<field> for a catalogued field, C:<class>:<char>
 * for a characteristic, H:<table>.<column> for a header column. Null for a class addition without a catalogued field
 * (its value is the class itself) or when the request names nothing the dialog offers.
 */
export function targetCodeOf(r: TargetFacts): string | null {
  if (r.changeAction === 'REPLACE_CLASS') return isBlank(r.oldValue) ? null : `R:${r.oldValue}`;
  if (!isBlank(r.fieldCode)) return `F:${r.fieldCode}`;
  if (r.changeAction === 'ADD_CLASS') return null;
  if (!isBlank(r.characteristicName)) return `C:${r.className ?? '*'}:${r.characteristicName}`;
  if (!isBlank(r.targetTable) && !isBlank(r.columnName)) return `H:${r.targetTable}.${r.columnName}`;
  return null;
}

/** The dialog's choice for the request's target, or null (the value is then free text, checked by the server). */
export function findTarget(r: TargetFacts, choices: readonly TargetChoice[]): TargetChoice | null {
  const code = targetCodeOf(r);
  if (code === null) return null;
  const exact = choices.find((c) => c.targetCode === code);
  if (exact) return exact;
  if (code.startsWith('C:') && !isBlank(r.characteristicName)) return choices.find((c) => c.targetCode === `C:*:${r.characteristicName}`) ?? null;
  return null;
}

/**
 * The value of a class addition without a catalogued field is the class itself: the procedure refuses another one
 * (50121), so the form does not offer to change it.
 */
export const valueIsFixed = (r: Pick<DetailRow, 'changeAction' | 'fieldCode'>): boolean => r.changeAction === 'ADD_CLASS' && isBlank(r.fieldCode);

/**
 * Why the form cannot be sent yet, or null. Provide value needs a value; Resubmit may keep the proposed one (empty).
 * A value is checked against the target's type, length and list when the target is known. The reason may be left as it
 * is (or emptied: the server then keeps the request's reason) but not made longer than 400 characters.
 */
export function resubmitProblem(
  mode: ResubmitMode,
  value: string,
  comment: string,
  target: TargetChoice | null,
  allowed: readonly string[],
  reason = ''
): string | null {
  const v = value.trim();
  if (mode === 'PROVIDE' && v === '') return 'Enter the value.';
  if (v.length > VALUE_MAX) return `Too long: ${v.length} of ${VALUE_MAX} characters.`;
  if (v !== '' && target !== null) {
    const problem = valueProblem(target, v, allowed);
    if (problem !== null) return problem;
  }
  if (comment.trim().length > COMMENT_MAX) return `The comment is too long: at most ${COMMENT_MAX} characters.`;
  if (reason.trim().length > REASON_MAX) return `The reason is too long: at most ${REASON_MAX} characters.`;
  return null;
}

/** The reason to send: only a changed one (trimmed); empty keeps the request's reason on the server. */
export function changedReason(current: string | null, edited: string): string {
  const next = edited.trim();
  return next === '' || next === (current ?? '').trim() ? '' : next;
}

/** What to tell the person once the request went back to the first stage. */
export function resubmitBanner(mode: ResubmitMode, requestRef: string, responsibleGroup: string, newValue: string | null): ResultBanner {
  const what = mode === 'PROVIDE' ? 'The value was provided' : 'The request was resubmitted';
  return {
    tone: 'success',
    title: `${requestRef}: ${what}. It now waits for ${responsibleGroup} (first stage) again.`,
    detail: isBlank(newValue) ? null : `Proposed value: ${newValue}.`,
  };
}
