import { beforeEach, describe, expect, it, vi } from 'vitest';

const { openPool, oneLakeRead } = vi.hoisted(() => ({ openPool: vi.fn(), oneLakeRead: vi.fn() }));

vi.mock('./sql.js', () => ({
  openPool,
  describeSqlError: (err: unknown) => ({
    number: (err as { number?: number } | null)?.number ?? null,
    message: err instanceof Error ? err.message : String(err),
    hint: null,
  }),
}));

vi.mock('./onelake.js', () => ({
  OneLakeError: class OneLakeError extends Error {},
  oneLakeRead,
}));

import { runEvolveFile, runExportBatches, runExportLines, runExportPending } from './export.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const getStorageToken = () => 'storage-token';
const EMAIL = 'export.admin@example.test';

interface Call {
  proc: string;
  inputs: Record<string, unknown>;
}

function makePool(answers: Record<string, unknown>) {
  const calls: Call[] = [];
  const all: Record<string, unknown> = { 'app.usp_identity_resolve': { recordset: [{ user_email: EMAIL }] }, ...answers };
  const pool = {
    request() {
      const inputs: Record<string, unknown> = {};
      const req = {
        input(name: string, _type: unknown, value: unknown) {
          inputs[name] = value;
          return req;
        },
        async execute(proc: string) {
          calls.push({ proc, inputs });
          const answer = all[proc];
          if (answer instanceof Error) throw answer;
          if (answer === undefined) throw new Error(`no answer set for ${proc}`);
          return answer;
        },
      };
      return req;
    },
    close: vi.fn().mockResolvedValue(undefined),
  };
  openPool.mockResolvedValue(pool);
  return calls;
}

const refusal = (n: number, m: string) => Object.assign(new Error(m), { number: n });
const procCalls = (calls: Call[], proc: string) => calls.filter((c) => c.proc === proc);

beforeEach(() => {
  openPool.mockReset();
  oneLakeRead.mockReset();
});

describe('runExportBatches', () => {
  it('maps the batches and the counts, as the verified caller', async () => {
    const calls = makePool({
      'app.usp_export_batches': {
        recordsets: [
          [
            {
              batch_id: 7, template_name: 'EVOLVE', template_version: null, generated_at_utc: new Date('2026-12-01T02:00:00Z'),
              generated_by: 'nb_export_evolve_01_build', status: 'NO_FILE', line_count: 3, held_count: 3,
              winshuttle_run_at_utc: null, records_uploaded: null, error_count: null, has_file: false,
            },
          ],
          [{ batch_count: 1, pending_count: 4 }],
        ],
      },
    });
    const r = await runExportBatches(TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    expect(procCalls(calls, 'app.usp_export_batches')[0]?.inputs['actor_email']).toBe(EMAIL);
    expect(r.batches[0]).toMatchObject({ batchId: 7, status: 'NO_FILE', heldCount: 3, hasFile: false, generatedAtUtc: '2026-12-01T02:00:00.000Z' });
    expect(r.batchCount).toBe(1);
    expect(r.pendingCount).toBe(4);
  });

  it('gives empty lists and zero counts when the data engineer has no batch yet', async () => {
    makePool({ 'app.usp_export_batches': { recordsets: [[], [{ batch_count: 0, pending_count: 0 }]] } });
    const r = await runExportBatches(TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    expect(r.batches).toEqual([]);
    expect(r.batchCount).toBe(0);
  });

  it('passes the admin refusal through', async () => {
    makePool({ 'app.usp_export_batches': refusal(50890, 'Only an admin can open EVOLVE export.') });
    const r = await runExportBatches(TOKEN, getSqlToken);
    expect(r.status).toBe('REFUSED');
    expect(r.errorCode).toBe(50890);
    expect(r.batches).toEqual([]);
  });

  it('refuses without a token and runs nothing', async () => {
    const calls = makePool({});
    const r = await runExportBatches(null, getSqlToken);
    expect(r.status).toBe('NOT_AUTHENTICATED');
    expect(calls).toHaveLength(0);
  });
});

describe('runExportLines', () => {
  it('sends the batch and a NULL status for all lines', async () => {
    const calls = makePool({ 'app.usp_export_lines': { recordset: [{ line_id: 1, sheet_name: 'EQUIPMENT_HEADER', change_request_id: 12, request_ref: 'CR-000012', line_status: 'HELD', validate_log: 'too long' }] } });
    const r = await runExportLines(7, '', TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    const c = procCalls(calls, 'app.usp_export_lines')[0];
    expect(c?.inputs['batch_id']).toBe(7);
    expect(c?.inputs['line_status']).toBeNull();
    expect(r.lines[0]).toMatchObject({ lineId: 1, lineStatus: 'HELD', requestRef: 'CR-000012', validateLog: 'too long' });
  });

  it('upper-cases a status filter', async () => {
    const calls = makePool({ 'app.usp_export_lines': { recordset: [] } });
    await runExportLines(7, 'held', TOKEN, getSqlToken);
    expect(procCalls(calls, 'app.usp_export_lines')[0]?.inputs['line_status']).toBe('HELD');
  });

  it('refuses an unknown status or a bad batch number before the database', async () => {
    const calls = makePool({});
    expect((await runExportLines(7, 'DONE', TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runExportLines(0, '', TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(calls).toHaveLength(0);
  });
});

describe('runExportPending', () => {
  it('maps the changes waiting for a file', async () => {
    makePool({ 'app.usp_export_pending': { recordset: [{ change_request_id: 12, request_ref: 'CR-000012', entity_type: 'EQUIPMENT', atlas_entity_id: 5, change_action: 'SET', target: 'manufacturer', approved_value: 'ACME', held_reason: null }] } });
    const r = await runExportPending(TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    expect(r.pending[0]).toMatchObject({ changeRequestId: 12, changeAction: 'SET', target: 'manufacturer', heldReason: null });
  });
});

describe('runEvolveFile', () => {
  it('reads only the path the procedure gives, with the storage token', async () => {
    makePool({ 'app.usp_export_file': { recordset: [{ batch_id: 7, lakehouse_path: 'Files/evolve/7.xlsx', file_name: '7.xlsx' }] } });
    oneLakeRead.mockResolvedValue(new Uint8Array([80, 75]));
    const r = await runEvolveFile(7, TOKEN, getSqlToken, getStorageToken);
    expect(r.ok).toBe(true);
    expect(oneLakeRead).toHaveBeenCalledWith(getStorageToken, 'Files/evolve/7.xlsx');
    expect(r.fileName).toBe('7.xlsx');
    expect(r.contentType).toContain('spreadsheetml');
    expect(r.dataBase64).toBe(Buffer.from([80, 75]).toString('base64'));
  });

  it('never reads outside Files/evolve/, even if a procedure answered so', async () => {
    makePool({ 'app.usp_export_file': { recordset: [{ batch_id: 7, lakehouse_path: 'Files/App/images/x.jpg', file_name: 'x.jpg' }] } });
    const r = await runEvolveFile(7, TOKEN, getSqlToken, getStorageToken);
    expect(r.ok).toBe(false);
    expect(oneLakeRead).not.toHaveBeenCalled();
  });

  it('passes "no file" through and reads nothing', async () => {
    makePool({ 'app.usp_export_file': refusal(50893, 'This batch has no file.') });
    const r = await runEvolveFile(7, TOKEN, getSqlToken, getStorageToken);
    expect(r.errorCode).toBe(50893);
    expect(oneLakeRead).not.toHaveBeenCalled();
  });
});
