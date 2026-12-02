/**
 * Labels for the data engineer's export statuses (handoff 13.3, L1533-1534; PLAN_3.0/11 section 10). An unknown value
 * is shown as it is, so a new status from him is never hidden.
 */
import { badge } from '@/components/ui';

export const BATCH_STATUS: Record<string, { label: string; look: string }> = {
  GENERATED: { label: 'File ready', look: badge.info },
  NO_FILE: { label: 'No file (all lines held)', look: badge.warning },
  UPLOADED: { label: 'Uploaded', look: badge.info },
  PROCESSED: { label: 'Processed', look: badge.success },
  FAILED: { label: 'Failed', look: badge.danger },
};

export const LINE_STATUS: Record<string, { label: string; look: string }> = {
  EXPORTED: { label: 'In the file', look: badge.info },
  HELD: { label: 'Held back', look: badge.warning },
  POSTED: { label: 'Posted in SAP', look: badge.success },
  REJECTED: { label: 'Rejected by SAP', look: badge.danger },
};

/** The line filter: '' = all. */
export const LINE_FILTERS: readonly { value: string; label: string }[] = [
  { value: '', label: 'All lines' },
  { value: 'HELD', label: 'Held back' },
  { value: 'EXPORTED', label: 'In the file' },
  { value: 'POSTED', label: 'Posted in SAP' },
  { value: 'REJECTED', label: 'Rejected by SAP' },
];

export const statusOf = (map: Record<string, { label: string; look: string }>, code: string) =>
  map[code] ?? { label: code || 'Unknown', look: badge.neutral };

/** "column" or "class / characteristic" of a line. */
export function lineTarget(l: { columnName: string | null; className: string | null; characteristic: string | null }): string {
  if (l.columnName) return l.columnName;
  if (l.className) return l.characteristic ? `${l.className} / ${l.characteristic}` : l.className;
  return '';
}
