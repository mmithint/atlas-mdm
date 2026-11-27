/**
 * The request statuses of version 2 (FINAL_PLAN_2.0/09 section 4.5, decision D-26) in the words people use, and the
 * badge colour that says whether someone still has to act. One place for S-2, S-3 and S-5.
 */
import { badge } from '@/components/ui';
import { BLANK, isBlank } from '@/lib/format';

export interface StatusLabel {
  text: string;
  className: string;
}

const LABELS: Readonly<Record<string, StatusLabel>> = {
  NEEDS_VALUE: { text: 'Needs a value', className: badge.warning },
  PENDING_RESPONSIBLE: { text: 'Waiting for the responsible stage', className: badge.warning },
  PENDING_ACCOUNTABLE: { text: 'Waiting for the accountable stage', className: badge.warning },
  RETURNED: { text: 'Returned for correction', className: badge.warning },
  APPROVED: { text: 'Approved, waiting for gold', className: badge.info },
  APPLIED: { text: 'In gold, waiting for SAP', className: badge.info },
  SUBMITTED: { text: 'Sent to SAP', className: badge.info },
  SAP_MISMATCH: { text: 'SAP shows another value', className: badge.warning },
  SAP_REJECTED: { text: 'SAP rejected the update', className: badge.warning },
  SAP_VERIFIED: { text: 'Verified in SAP', className: badge.success },
  ATLAS_ONLY: { text: 'Applied (ATLAS only)', className: badge.success },
  STALE: { text: 'Not applied: the value changed', className: badge.neutral },
  SUPERSEDED: { text: 'Superseded by a later change', className: badge.neutral },
  REJECTED: { text: 'Rejected', className: badge.neutral },
  CANCELLED: { text: 'Withdrawn', className: badge.neutral },
};

export function statusBadge(status: string): StatusLabel {
  return LABELS[status] ?? { text: status.toLowerCase().replace(/_/g, ' '), className: badge.neutral };
}

/** What a request changes, in the words of a list (S-2, S-3, S-5). */
export interface TargetTextInput {
  changeAction?: string | null;
  oldValue?: string | null;
  newValue?: string | null;
  targetLabel?: string | null;
  fieldCode?: string | null;
}

const blankAsDash = (v: string | null | undefined): string => (isBlank(v) ? BLANK : String(v));

/**
 * The target of a request in a few words: a class replacement (D-75, change action REPLACE_CLASS) reads
 * "Replace class: <old> → <new>"; anything else is its stored label (or its field code). Empty when neither is known.
 */
export function targetText(row: TargetTextInput): string {
  if (row.changeAction === 'REPLACE_CLASS') return `Replace class: ${blankAsDash(row.oldValue)} → ${blankAsDash(row.newValue)}`;
  return row.targetLabel || row.fieldCode || '';
}

/** Gold's sync status of an applied change (gold.applied_change.sync_status) in words. */
export function sapStatusText(sapStatus: string | null): string | null {
  switch (sapStatus) {
    case null:
      return null;
    case 'PendingSAP':
      return 'waiting for SAP';
    case 'Submitted':
      return 'in an EVOLVE file';
    case 'InSync':
      return 'SAP matches';
    case 'Mismatch':
      return 'SAP differs';
    case 'Rejected':
      return 'SAP rejected';
    case 'AtlasOnly':
      return 'ATLAS only';
    case 'Stale':
      return 'stale';
    case 'Superseded':
      return 'superseded';
    default:
      return sapStatus;
  }
}
