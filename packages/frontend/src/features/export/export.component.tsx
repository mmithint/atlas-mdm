/**
 * EVOLVE export (S-11; APP-9b; PLAN_3.0/11 section 10; decisions D-137 to D-140). Admins only (the route and every
 * procedure check it).
 *
 * EVOLVE is Oxy's Excel template for loading changes into SAP. The data engineer's export notebook writes one file per
 * night from the approved changes in gold, and records each run (batch) and each line. This page shows them (EXP-01,
 * EXP-03), downloads a batch's file (EXP-02), links each line to its request (EXP-04) and lists the approved changes
 * still waiting for a file (EXP-05). Until his notebook runs there is no batch: the page says so (EXP-06, D-60).
 */
import { useState } from 'react';

import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { formatUtc, orBlank } from '@/lib/format';
import { Panel, Table, cellClass, rowClass } from '@/features/admin/admin-ui';

import {
  downloadEvolveFile,
  loadExportBatches,
  loadExportLines,
  loadExportPending,
  type ExportBatch,
  type ExportLine,
  type ExportPending,
} from './export-api';
import { BATCH_STATUS, LINE_FILTERS, LINE_STATUS, lineTarget, statusOf } from './export-model';

export function ExportPage() {
  const batches = useLoad('export-batches', loadExportBatches);
  const [selected, setSelected] = useState<number | null>(null);

  return (
    <div className="space-y-600">
      <header>
        <h1 className="text-700 font-semibold">EVOLVE export</h1>
        <p className="mt-100 max-w-3xl text-300 text-muted-foreground">
          The files built every night for the SAP loader from the approved changes in gold, what each line carried, which lines were held back and why,
          and the approved changes still waiting for a file.
        </p>
      </header>

      {batches.status === 'loading' ? <LoadingState rows={4} label="Loading the export batches" /> : null}
      {batches.status === 'error' ? <ErrorState message={batches.message} onRetry={batches.retry} /> : null}
      {batches.status === 'ready' ? (
        batches.data.batchCount === 0 ? (
          <section className={`${card} p-500`}>
            <EmptyState
              title="No EVOLVE file yet"
              hint="The export runs every night once the data engineer's export is delivered. Approved changes wait below until then."
            />
          </section>
        ) : (
          <BatchList batches={batches.data.batches} selected={selected} onSelect={setSelected} />
        )
      ) : null}

      {selected !== null ? <BatchLines key={selected} batchId={selected} onClose={() => setSelected(null)} /> : null}

      {/* <PendingList count={batches.status === 'ready' ? batches.data.pendingCount : null} /> */}
    </div>
  );
}

/* ---- EXP-01, EXP-02 batches ------------------------------------------------------------------------------------- */

function BatchList({ batches, selected, onSelect }: { batches: ExportBatch[]; selected: number | null; onSelect: (id: number) => void }) {
  const [busy, setBusy] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);

  const download = async (id: number) => {
    setBusy(id);
    setError(null);
    try {
      await downloadEvolveFile(id);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(null);
    }
  };

  return (
    <Panel title="Batches" hint="One row per nightly run, newest first. Select a batch to see its lines.">
      {error ? (
        <p role="alert" className="mx-400 my-300 rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
          {error}
        </p>
      ) : null}
      <Table head={['Batch', 'Generated', 'Template', 'Status', 'Lines', 'Held', 'Winshuttle', 'File', '']}>
        {batches.map((b) => {
          const st = statusOf(BATCH_STATUS, b.status);
          return (
            <tr key={b.batchId} className={`${rowClass} ${selected === b.batchId ? 'bg-row-hover' : ''}`}>
              <td className={`${cellClass} tabular-nums`}>{b.batchId}</td>
              <td className={cellClass}>
                {formatUtc(b.generatedAtUtc)}
                <span className="block text-200 text-muted-foreground">{b.generatedBy}</span>
              </td>
              <td className={cellClass}>
                {b.templateName}
                {b.templateVersion ? <span className="text-muted-foreground"> {b.templateVersion}</span> : null}
              </td>
              <td className={cellClass}>
                <span className={st.look}>{st.label}</span>
              </td>
              <td className={`${cellClass} tabular-nums`}>{b.lineCount}</td>
              <td className={`${cellClass} tabular-nums`}>{b.heldCount}</td>
              <td className={cellClass}>
                {b.winshuttleRunAtUtc ? (
                  <>
                    {formatUtc(b.winshuttleRunAtUtc)}
                    <span className="block text-200 text-muted-foreground">
                      {orBlank(b.recordsUploaded)} uploaded, {orBlank(b.errorCount)} errors
                    </span>
                  </>
                ) : (
                  <span className="text-muted-foreground">Not loaded yet</span>
                )}
              </td>
              <td className={cellClass}>
                {b.hasFile ? (
                  <button type="button" className={button.small} disabled={busy !== null} onClick={() => void download(b.batchId)}>
                    {busy === b.batchId ? 'Downloading…' : 'Download'}
                  </button>
                ) : (
                  <span className="text-muted-foreground">No file</span>
                )}
              </td>
              <td className={cellClass}>
                <button type="button" className={button.small} aria-pressed={selected === b.batchId} onClick={() => onSelect(b.batchId)}>
                  Lines
                </button>
              </td>
            </tr>
          );
        })}
      </Table>
    </Panel>
  );
}

/* ---- EXP-03, EXP-04 lines of one batch ---------------------------------------------------------------------------- */

function BatchLines({ batchId, onClose }: { batchId: number; onClose: () => void }) {
  const [filter, setFilter] = useState('');
  const lines = useLoad(`export-lines|${batchId}|${filter}`, () => loadExportLines(batchId, filter));

  return (
    <Panel
      title={`Lines of batch ${batchId}`}
      hint="Held lines first. A held line is not in the file; the reason is in the check result, and the change waits for a new approved change."
      actions={
        <>
          <label className="flex items-center gap-200 text-300">
            <span>Show</span>
            <select className={`${input} w-auto`} value={filter} onChange={(e) => setFilter(e.target.value)}>
              {LINE_FILTERS.map((f) => (
                <option key={f.value} value={f.value}>
                  {f.label}
                </option>
              ))}
            </select>
          </label>
          <button type="button" className={button.small} onClick={onClose}>
            Close
          </button>
        </>
      }
    >
      {lines.status === 'loading' ? <LoadingState rows={3} label="Loading the lines" /> : null}
      {lines.status === 'error' ? <ErrorState message={lines.message} onRetry={lines.retry} /> : null}
      {lines.status === 'ready' ? <LineTable lines={lines.data} /> : null}
    </Panel>
  );
}

function LineTable({ lines }: { lines: ExportLine[] }) {
  return (
    <Table head={['Sheet / row', 'SAP key', 'Field', 'Value sent', 'Status', 'Check result', 'Winshuttle', 'Request']} empty={lines.length === 0 ? 'No lines.' : null}>
      {lines.map((l) => {
        const st = statusOf(LINE_STATUS, l.lineStatus);
        return (
          <tr key={l.lineId} className={rowClass}>
            <td className={cellClass}>
              {l.sheetName}
              <span className="block text-200 text-muted-foreground">row {orBlank(l.excelRow)}</span>
            </td>
            <td className={cellClass}>{orBlank(l.sapKey)}</td>
            <td className={cellClass}>{lineTarget(l) || '—'}</td>
            <td className={`${cellClass} break-words`}>{orBlank(l.exportedValue)}</td>
            <td className={cellClass}>
              <span className={st.look}>{st.label}</span>
            </td>
            <td className={`${cellClass} break-words`}>{orBlank(l.validateLog)}</td>
            <td className={`${cellClass} break-words`}>{orBlank(l.winshuttleResult)}</td>
            <td className={cellClass}>
              <a className="text-link underline-offset-2 hover:underline" href={hrefFor(`/requests/${l.changeRequestId}`)}>
                {l.requestRef ?? `#${l.changeRequestId}`}
              </a>
            </td>
          </tr>
        );
      })}
    </Table>
  );
}

/* ---- EXP-05 waiting for a file ------------------------------------------------------------------------------------ */

function PendingList({ count }: { count: number | null }) {
  const pending = useLoad('export-pending', loadExportPending);
  return (
    <Panel
      title={`Waiting for a file${count === null ? '' : ` (${count})`}`}
      hint="Approved changes applied in gold and not yet in an EVOLVE file, oldest first. ATLAS-only changes are never exported, so they are not listed."
    >
      {pending.status === 'loading' ? <LoadingState rows={3} label="Loading the waiting changes" /> : null}
      {pending.status === 'error' ? <ErrorState message={pending.message} onRetry={pending.retry} /> : null}
      {pending.status === 'ready' ? <PendingTable rows={pending.data} /> : null}
    </Panel>
  );
}

function PendingTable({ rows }: { rows: ExportPending[] }) {
  return (
    <Table
      head={['Request', 'Object', 'Change', 'Field', 'Approved value', 'Approved', 'Held reason']}
      empty={rows.length === 0 ? 'Nothing is waiting: no approved change is in gold without a file.' : null}
    >
      {rows.map((p) => (
        <tr key={p.changeRequestId} className={rowClass}>
          <td className={cellClass}>
            <a className="text-link underline-offset-2 hover:underline" href={hrefFor(`/requests/${p.changeRequestId}`)}>
              {p.requestRef ?? `#${p.changeRequestId}`}
            </a>
          </td>
          <td className={cellClass}>
            {p.entityType}
            {p.atlasEntityId !== null ? <span className="text-muted-foreground"> {p.atlasEntityId}</span> : null}
          </td>
          <td className={cellClass}>{p.changeAction}</td>
          <td className={cellClass}>{orBlank(p.target)}</td>
          <td className={`${cellClass} break-words`}>{orBlank(p.approvedValue)}</td>
          <td className={cellClass}>{formatUtc(p.approvedAtUtc)}</td>
          <td className={`${cellClass} break-words`}>{orBlank(p.heldReason)}</td>
        </tr>
      ))}
    </Table>
  );
}
