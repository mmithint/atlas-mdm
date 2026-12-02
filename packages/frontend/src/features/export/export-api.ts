/**
 * PREVIEW version of the EVOLVE export calls: answers from sample data so the screen can be designed without Fabric.
 * Same exports and result shapes as `mig/gold-v2`; to go live, restore that branch's `export-api.ts` (it calls
 * `getExportBatches`, `getExportLines`, `getExportPending` and `getEvolveFile`). The screen files need no change.
 */
export interface ExportBatch {
  batchId: number;
  templateName: string;
  templateVersion: string | null;
  generatedAtUtc: string | null;
  generatedBy: string;
  status: string;
  lineCount: number;
  heldCount: number;
  winshuttleRunAtUtc: string | null;
  recordsUploaded: number | null;
  errorCount: number | null;
  hasFile: boolean;
}
export interface ExportLine {
  lineId: number;
  sheetName: string;
  excelRow: number | null;
  sapKey: string | null;
  columnName: string | null;
  className: string | null;
  characteristic: string | null;
  exportedValue: string | null;
  changeRequestId: number;
  requestRef: string | null;
  winshuttleResult: string | null;
  validateLog: string | null;
  lineStatus: string;
}
export interface ExportPending {
  changeRequestId: number;
  requestRef: string | null;
  entityType: string;
  atlasEntityId: number | null;
  changeAction: string;
  target: string | null;
  approvedValue: string | null;
  approvedAtUtc: string | null;
  appliedAtUtc: string | null;
  heldReason: string | null;
}
export interface ExportBatchesAnswer {
  batchCount: number;
  pendingCount: number;
  batches: ExportBatch[];
}

const BATCHES: ExportBatch[] = [
  { batchId: 12, templateName: 'EVOLVE_Equipment', templateVersion: 'v3.2', generatedAtUtc: '2026-11-30T02:10:00Z', generatedBy: 'Nightly export (sample)', status: 'GENERATED', lineCount: 14, heldCount: 2, winshuttleRunAtUtc: null, recordsUploaded: null, errorCount: null, hasFile: true },
  { batchId: 11, templateName: 'EVOLVE_Equipment', templateVersion: 'v3.2', generatedAtUtc: '2026-11-29T02:10:00Z', generatedBy: 'Nightly export (sample)', status: 'PROCESSED', lineCount: 9, heldCount: 0, winshuttleRunAtUtc: '2026-11-29T05:30:00Z', recordsUploaded: 9, errorCount: 0, hasFile: true },
  { batchId: 10, templateName: 'EVOLVE_Equipment', templateVersion: 'v3.1', generatedAtUtc: '2026-11-28T02:10:00Z', generatedBy: 'Nightly export (sample)', status: 'FAILED', lineCount: 6, heldCount: 1, winshuttleRunAtUtc: '2026-11-28T05:30:00Z', recordsUploaded: 4, errorCount: 2, hasFile: true },
  { batchId: 9, templateName: 'EVOLVE_Equipment', templateVersion: 'v3.1', generatedAtUtc: '2026-11-27T02:10:00Z', generatedBy: 'Nightly export (sample)', status: 'NO_FILE', lineCount: 3, heldCount: 3, winshuttleRunAtUtc: null, recordsUploaded: null, errorCount: null, hasFile: false },
];

const LINES: Record<number, ExportLine[]> = {
  12: [
    { lineId: 101, sheetName: 'Equipment', excelRow: 4, sapKey: 'H-1001', columnName: 'MANUFACTURER', className: null, characteristic: null, exportedValue: 'Cameron', changeRequestId: 5021, requestRef: 'CR-5021', winshuttleResult: null, validateLog: null, lineStatus: 'EXPORTED' },
    { lineId: 102, sheetName: 'Characteristics', excelRow: 7, sapKey: 'H-1001', columnName: null, className: 'HEATER', characteristic: 'DESIGN_PRESSURE', exportedValue: '150 psi', changeRequestId: 5021, requestRef: 'CR-5021', winshuttleResult: null, validateLog: null, lineStatus: 'EXPORTED' },
    { lineId: 103, sheetName: 'Equipment', excelRow: 9, sapKey: 'H-2210', columnName: 'MODEL_NUMBER', className: null, characteristic: null, exportedValue: 'XR-400', changeRequestId: 5024, requestRef: 'CR-5024', winshuttleResult: null, validateLog: 'Class not released in SAP yet', lineStatus: 'HELD' },
    { lineId: 104, sheetName: 'Equipment', excelRow: 12, sapKey: 'H-3302', columnName: 'SERIAL_NUMBER', className: null, characteristic: null, exportedValue: 'SN-88231', changeRequestId: 5027, requestRef: 'CR-5027', winshuttleResult: null, validateLog: null, lineStatus: 'EXPORTED' },
  ],
  11: [
    { lineId: 91, sheetName: 'Equipment', excelRow: 4, sapKey: 'H-0912', columnName: 'MANUFACTURER', className: null, characteristic: null, exportedValue: 'Honeywell', changeRequestId: 5003, requestRef: 'CR-5003', winshuttleResult: 'Posted', validateLog: null, lineStatus: 'POSTED' },
  ],
  10: [
    { lineId: 81, sheetName: 'Equipment', excelRow: 5, sapKey: 'H-0771', columnName: 'MODEL_NUMBER', className: null, characteristic: null, exportedValue: 'ZZ-9', changeRequestId: 4990, requestRef: 'CR-4990', winshuttleResult: 'Material type not allowed', validateLog: null, lineStatus: 'REJECTED' },
  ],
  9: [],
};

const PENDING: ExportPending[] = [
  { changeRequestId: 5030, requestRef: 'CR-5030', entityType: 'HEATER', atlasEntityId: 1042, changeAction: 'UPDATE', target: 'MANUFACTURER', approvedValue: 'Cameron', approvedAtUtc: '2026-12-01T14:05:00Z', appliedAtUtc: null, heldReason: null },
  { changeRequestId: 5031, requestRef: 'CR-5031', entityType: 'HEATER', atlasEntityId: 1043, changeAction: 'UPDATE', target: 'HEATER / DESIGN_PRESSURE', approvedValue: '200 psi', approvedAtUtc: '2026-12-01T15:40:00Z', appliedAtUtc: null, heldReason: 'Waiting for the next nightly run' },
];

const later = <T,>(v: T): Promise<T> => Promise.resolve(v);

export const loadExportBatches = (): Promise<ExportBatchesAnswer> => later({ batchCount: BATCHES.length, pendingCount: PENDING.length, batches: BATCHES });

export const loadExportLines = (batchId: number, lineStatus: string): Promise<ExportLine[]> =>
  later((LINES[batchId] ?? []).filter((l) => !lineStatus || l.lineStatus === lineStatus));

export const loadExportPending = (): Promise<ExportPending[]> => later(PENDING);

/** Preview: no real file exists, so the download is a small text file. */
export async function downloadEvolveFile(batchId: number): Promise<void> {
  const url = URL.createObjectURL(new Blob([`Sample EVOLVE file for batch ${batchId}\n`], { type: 'text/plain' }));
  try {
    const link = document.createElement('a');
    link.href = url;
    link.download = `evolve_${batchId}_sample.txt`;
    document.body.appendChild(link);
    link.click();
    link.remove();
  } finally {
    URL.revokeObjectURL(url);
  }
}
