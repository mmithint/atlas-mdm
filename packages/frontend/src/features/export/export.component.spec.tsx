import { fireEvent, render, screen, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const fns = vi.hoisted(() => ({ getExportBatches: vi.fn(), getExportLines: vi.fn(), getExportPending: vi.fn(), getEvolveFile: vi.fn() }));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { ExportPage } from './export.component';
import { lineTarget, statusOf, BATCH_STATUS } from './export-model';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };

const BATCH = {
  batchId: 7,
  templateName: 'EVOLVE',
  templateVersion: null,
  generatedAtUtc: '2026-12-01T02:00:00.000Z',
  generatedBy: 'nb_export_evolve_01_build',
  status: 'GENERATED',
  lineCount: 2,
  heldCount: 1,
  winshuttleRunAtUtc: null,
  recordsUploaded: null,
  errorCount: null,
  hasFile: true,
};

const PENDING = {
  changeRequestId: 12,
  requestRef: 'CR-000012',
  entityType: 'EQUIPMENT',
  atlasEntityId: 5,
  changeAction: 'SET',
  target: 'manufacturer',
  approvedValue: 'SYNTHETIC-ACME',
  approvedAtUtc: '2026-11-30T10:00:00.000Z',
  appliedAtUtc: null,
  heldReason: 'value too long',
};

beforeEach(() => {
  Object.values(fns).forEach((f) => f.mockReset());
  fns.getExportPending.mockResolvedValue({ ...OK, pending: [] });
});

describe('S-11 EVOLVE export', () => {
  it('shows the waiting state while the data engineer has no batch yet (EXP-06), and the waiting changes', async () => {
    fns.getExportBatches.mockResolvedValue({ ...OK, batches: [], batchCount: 0, pendingCount: 1 });
    fns.getExportPending.mockResolvedValue({ ...OK, pending: [PENDING] });
    render(<ExportPage />);
    expect(await screen.findByText('No EVOLVE file yet')).toBeTruthy();
    expect(await screen.findByText('Waiting for a file (1)')).toBeTruthy();
    const link = await screen.findByRole('link', { name: 'CR-000012' });
    expect(link.getAttribute('href')).toContain('/requests/12');
    expect(screen.getByText('value too long')).toBeTruthy();
  });

  it('lists batches with their status label and opens the lines of one, held first, linked to the request', async () => {
    fns.getExportBatches.mockResolvedValue({ ...OK, batches: [BATCH], batchCount: 1, pendingCount: 0 });
    fns.getExportLines.mockResolvedValue({
      ...OK,
      lines: [
        {
          lineId: 1, sheetName: 'EQUIPMENT_HEADER', excelRow: 2, sapKey: 'SYNTH-1', columnName: 'MANUFACTURER', className: null, characteristic: null,
          exportedValue: null, changeRequestId: 12, requestRef: 'CR-000012', winshuttleResult: null, validateLog: 'value too long', lineStatus: 'HELD',
        },
      ],
    });
    render(<ExportPage />);
    expect(await screen.findByText('File ready')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Download' })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Lines' }));
    expect(await screen.findByText('Lines of batch 7')).toBeTruthy();
    expect(await screen.findByText('Held back', { selector: 'span' })).toBeTruthy();
    expect(fns.getExportLines).toHaveBeenCalledWith({ batchId: 7, lineStatus: '' });

    const filter = screen.getByRole('combobox');
    fireEvent.change(filter, { target: { value: 'HELD' } });
    await screen.findAllByText('value too long');
    expect(fns.getExportLines).toHaveBeenLastCalledWith({ batchId: 7, lineStatus: 'HELD' });
  });

  it('offers no download for a batch without a file', async () => {
    fns.getExportBatches.mockResolvedValue({ ...OK, batches: [{ ...BATCH, status: 'NO_FILE', hasFile: false }], batchCount: 1, pendingCount: 0 });
    render(<ExportPage />);
    const row = (await screen.findByText('No file (all lines held)')).closest('tr');
    expect(row).toBeTruthy();
    expect(within(row as HTMLElement).queryByRole('button', { name: 'Download' })).toBeNull();
  });

  it("shows the server's sentence when the read is refused", async () => {
    fns.getExportBatches.mockResolvedValue({ ...OK, ok: false, status: 'REFUSED', error: 'Only an admin can open EVOLVE export.', errorCode: 50890, batches: [], batchCount: 0, pendingCount: 0 });
    render(<ExportPage />);
    expect(await screen.findByText(/Only an admin can open EVOLVE export/)).toBeTruthy();
  });
});

describe('export-model', () => {
  it('names a line by column, or by class and characteristic', () => {
    expect(lineTarget({ columnName: 'MANUFACTURER', className: null, characteristic: null })).toBe('MANUFACTURER');
    expect(lineTarget({ columnName: null, className: 'H_HEATER', characteristic: 'HEAT_DUTY' })).toBe('H_HEATER / HEAT_DUTY');
  });

  it('shows an unknown status as it is', () => {
    expect(statusOf(BATCH_STATUS, 'NEW_ONE').label).toBe('NEW_ONE');
  });
});
