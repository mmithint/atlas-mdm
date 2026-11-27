/**
 * When the S-5 "Fix" button on a rule badge may be used (APP-5). Pure, so it is tested without a browser.
 */
import { fixReason } from '../rules/rules-model';

import type { RuleStatusRow } from './equipment-api';

/** What the "Fix" button hands to the request dialog. */
export interface FixStart {
  targetCode: string;
  value: string;
  reason: string;
}

/**
 * Why "Fix" cannot be used on a badge, or null when it can. A finding that already became a request shows that
 * request instead; the server decides everything else (target allowed, value valid) when the request is submitted.
 */
export function fixBlock(row: RuleStatusRow, requestBlock: (targetCode: string | null) => string | null, offered: (code: string) => boolean): string | null {
  if (row.ruleStatus !== 'INVALID') return 'Nothing to fix.';
  if (row.requestId !== null) return 'This finding is already a request.';
  if (row.fixTargetCode === null) return 'The rule points at something a change request cannot change.';
  if (!offered(row.fixTargetCode)) {
    return row.fixTargetCode.startsWith('R:') ? 'You may not ask to replace this class.' : 'You may not request a change to this field.';
  }
  return requestBlock(row.fixTargetCode);
}

/**
 * What "Fix" opens the request dialog with: the rule's target and value, and a reason. A rule that proposes replacing a
 * class (D-75, DET-03) names the class replaced in its target (R:<class>) and the new class as its value; when the
 * server gives no request value, the rule's proposed value is the new class. Null when there is no target.
 */
export function fixStart(row: RuleStatusRow): FixStart | null {
  if (row.fixTargetCode === null) return null;
  const value = row.fixValue ?? (row.fixTargetCode.startsWith('R:') ? row.proposedValue : null) ?? '';
  return { targetCode: row.fixTargetCode, value, reason: fixReason(row.ruleId, row.violationDescription) };
}
