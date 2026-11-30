/**
 * The EVOLVE export functions (APP-9b; PLAN_3.0/11 section 10; decisions D-137 to D-140).
 *
 * EVOLVE is Oxy's Excel template for loading changes into SAP. The data engineer's export notebook writes the file to
 * the lakehouse (`ATLAS_LH/Files/evolve/<batch_id>.xlsx`) and records each run and line in evolve.export_batch /
 * export_line. This page only reads them; it never writes his tables or his folder.
 *
 * Thin, like every function (D-03): the caller comes from the verified token (runner.ts), ONE procedure runs, its
 * answer is renamed. Who may read (admins only) and which path may be read are decided in the procedures
 * (app.usp_export_*). getEvolveFile then reads that one file through OneLake with the app's identity, as getPhoto does
 * (D-112, D-138); the browser never gets a storage URL or a token.
 */
import sql from 'mssql';

import { OneLakeError, oneLakeRead } from './onelake.js';
import { act, invalid, num, on, str, text, whole, word, type Envelope, type Row } from './runner.js';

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

export type ExportBatchesResult = Envelope & { batches: ExportBatch[]; batchCount: number; pendingCount: number };
export type ExportLinesResult = Envelope & { lines: ExportLine[] };
export type ExportPendingResult = Envelope & { pending: ExportPending[] };
export type EvolveFileResult = Envelope & { batchId: number | null; fileName: string | null; contentType: string | null; dataBase64: string | null };

/** Line statuses of the handoff (13.3); '' = all (checked again in app.usp_export_lines, 50892). */
export const LINE_STATUSES = ['', 'EXPORTED', 'HELD', 'POSTED', 'REJECTED'] as const;
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const MAX_INT = 2_147_483_647;
const n0 = (v: unknown): number => num(v) ?? 0;

const toBatch = (r: Row): ExportBatch => ({
  batchId: n0(r['batch_id']),
  templateName: str(r['template_name']) ?? '',
  templateVersion: str(r['template_version']),
  generatedAtUtc: str(r['generated_at_utc']),
  generatedBy: str(r['generated_by']) ?? '',
  status: str(r['status']) ?? '',
  lineCount: n0(r['line_count']),
  heldCount: n0(r['held_count']),
  winshuttleRunAtUtc: str(r['winshuttle_run_at_utc']),
  recordsUploaded: num(r['records_uploaded']),
  errorCount: num(r['error_count']),
  hasFile: on(r['has_file']),
});

const toLine = (r: Row): ExportLine => ({
  lineId: n0(r['line_id']),
  sheetName: str(r['sheet_name']) ?? '',
  excelRow: num(r['excel_row']),
  sapKey: str(r['sap_key']),
  columnName: str(r['column_name']),
  className: str(r['class_name']),
  characteristic: str(r['characteristic']),
  exportedValue: str(r['exported_value']),
  changeRequestId: n0(r['change_request_id']),
  requestRef: str(r['request_ref']),
  winshuttleResult: str(r['winshuttle_result']),
  validateLog: str(r['validate_log']),
  lineStatus: str(r['line_status']) ?? '',
});

const toPending = (r: Row): ExportPending => ({
  changeRequestId: n0(r['change_request_id']),
  requestRef: str(r['request_ref']),
  entityType: str(r['entity_type']) ?? '',
  atlasEntityId: num(r['atlas_entity_id']),
  changeAction: str(r['change_action']) ?? '',
  target: str(r['target']),
  approvedValue: str(r['approved_value']),
  approvedAtUtc: str(r['approved_at_utc']),
  appliedAtUtc: str(r['applied_at_utc']),
  heldReason: str(r['held_reason']),
});

/** EXP-01, EXP-06: the batches, newest first, and the two counts. */
export async function runExportBatches(accessToken: string | null | undefined, getSqlToken: () => string): Promise<ExportBatchesResult> {
  const empty = { batches: [] as ExportBatch[], batchCount: 0, pendingCount: 0 };
  return act('getExportBatches', 'read the EVOLVE export batches', accessToken, getSqlToken, empty, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_export_batches');
    const sets = (r.recordsets ?? []) as Row[][];
    const s = sets[1]?.[0];
    return { batches: (sets[0] ?? []).map(toBatch), batchCount: n0(s?.['batch_count']), pendingCount: n0(s?.['pending_count']) };
  });
}

/** EXP-03, EXP-04: the lines of one batch, optionally one status. */
export async function runExportLines(
  batchId: number,
  lineStatus: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<ExportLinesResult> {
  const started = performance.now();
  const empty = { lines: [] as ExportLine[] };
  let id: number;
  let st: string;
  try {
    id = whole('The batch', batchId, 1, MAX_INT);
    const typed = text('The line status', lineStatus ?? '', 12);
    st = typed === '' ? '' : word('The line status', typed, LINE_STATUSES.slice(1));
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getExportLines', 'read the lines of the EVOLVE batch', accessToken, getSqlToken, empty, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('batch_id', sql.Int, id)
      .input('line_status', sql.NVarChar(12), st === '' ? null : st)
      .execute<Row>('app.usp_export_lines');
    return { lines: (r.recordset ?? []).map(toLine) };
  });
}

/** EXP-05: approved changes in gold waiting for a file. */
export async function runExportPending(accessToken: string | null | undefined, getSqlToken: () => string): Promise<ExportPendingResult> {
  return act('getExportPending', 'read the changes waiting for an EVOLVE file', accessToken, getSqlToken, { pending: [] as ExportPending[] }, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_export_pending');
    return { pending: (r.recordset ?? []).map(toPending) };
  });
}

/** EXP-02 (D-138): the file of one batch, as base64. The procedure decides who may and which path. */
export async function runEvolveFile(
  batchId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string,
  getStorageToken: () => string
): Promise<EvolveFileResult> {
  const started = performance.now();
  const empty = { batchId: null as number | null, fileName: null as string | null, contentType: null as string | null, dataBase64: null as string | null };
  let id: number;
  try {
    id = whole('The batch', batchId, 1, MAX_INT);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getEvolveFile', 'read the EVOLVE file', accessToken, getSqlToken, empty, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).input('batch_id', sql.Int, id).execute<Row>('app.usp_export_file');
    const row = r.recordset?.[0];
    const path = str(row?.['lakehouse_path']);
    if (!path || !path.startsWith('Files/evolve/')) throw new OneLakeError('The batch has no file to read.', null);
    const bytes = await oneLakeRead(getStorageToken, path);
    return { batchId: num(row?.['batch_id']), fileName: str(row?.['file_name']), contentType: XLSX, dataBase64: Buffer.from(bytes).toString('base64') };
  });
}
