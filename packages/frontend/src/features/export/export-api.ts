/**
 * The EVOLVE export calls (APP-9b; PLAN_3.0/11 section 10; D-137, D-138). Every rule (admins only, which file may be
 * read) is in app.usp_export_*; `unwrapAct` turns a refused or failed answer into an exception carrying the server's
 * own sentence.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type Out<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['output'];
export type ExportBatchesAnswer = Out<'getExportBatches'>;
export type ExportBatch = ExportBatchesAnswer['batches'][number];
export type ExportLine = Out<'getExportLines'>['lines'][number];
export type ExportPending = Out<'getExportPending'>['pending'][number];

const fn = async () => (await getRayfinClient()).functions;

export const loadExportBatches = async (): Promise<ExportBatchesAnswer> => unwrapAct(await (await fn()).getExportBatches.invoke());

export const loadExportLines = async (batchId: number, lineStatus: string): Promise<ExportLine[]> =>
  unwrapAct(await (await fn()).getExportLines.invoke({ batchId, lineStatus })).lines;

export const loadExportPending = async (): Promise<ExportPending[]> => unwrapAct(await (await fn()).getExportPending.invoke()).pending;

/** EXP-02: the batch's file, saved by the browser under its own name. */
export async function downloadEvolveFile(batchId: number): Promise<void> {
  const a = unwrapAct(await (await fn()).getEvolveFile.invoke({ batchId }));
  const bytes = Uint8Array.from(atob(a.dataBase64 ?? ''), (c) => c.charCodeAt(0));
  const url = URL.createObjectURL(new Blob([bytes], { type: a.contentType ?? 'application/octet-stream' }));
  try {
    const link = document.createElement('a');
    link.href = url;
    link.download = a.fileName ?? `evolve_${batchId}.xlsx`;
    document.body.appendChild(link);
    link.click();
    link.remove();
  } finally {
    URL.revokeObjectURL(url);
  }
}
