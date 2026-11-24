/**
 * When the S-5 "Fix" button on a rule badge may be used (APP-5). Pure, so it is tested without a browser.
 */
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
  if (!offered(row.fixTargetCode)) return 'You may not request a change to this field.';
  return requestBlock(row.fixTargetCode);
}
