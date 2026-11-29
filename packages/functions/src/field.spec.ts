import { beforeEach, describe, expect, it, vi } from 'vitest';

const { openPool, oneLakeWrite, oneLakeRead, oneLakeDelete } = vi.hoisted(() => ({
  openPool: vi.fn(),
  oneLakeWrite: vi.fn(),
  oneLakeRead: vi.fn(),
  oneLakeDelete: vi.fn(),
}));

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
  oneLakeWrite,
  oneLakeRead,
  oneLakeDelete,
}));

import {
  photoPath,
  runEquipmentVerification,
  runFieldEquipment,
  runFieldForm,
  runFieldLocations,
  runGetPhoto,
  runListPhotos,
  runNearestLocations,
  runSubmitFieldVisit,
  runUploadPhoto,
  type SubmitFieldVisitInput,
} from './field.js';

const ID = '11111111-2222-3333-4444-555555555555';
const VISIT = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const getStorageToken = () => 'storage-token';
const EMAIL = 'field.person@example.test';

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

const business = (calls: Call[]) => calls.filter((c) => c.proc !== 'app.usp_identity_resolve');
const refusal = (number: number, message: string) => Object.assign(new Error(message), { number });

const VISIT_INPUT: SubmitFieldVisitInput = {
  submissionId: VISIT,
  atlasEquipmentId: 42,
  onSite: 'yes',
  searchMode: 'manual_facility',
  businessUnit: 'BU-1',
  subAsset: 'PC-1',
  facility: 'FAC-1',
  well: '',
  finalParentAtlasFlocId: 7,
  latitude: '',
  longitude: '',
  deviceEntryUtc: '',
  marksJson: '[{"field_code":"MANUFACTURER","mark":"VERIFIED_CORRECT"}]',
  valuesJson: '',
};

const VISIT_SETS = {
  recordsets: [
    [{ submission_id: VISIT.toUpperCase(), atlas_equipment_id: 42, on_site_verified: 'YES', marked_verified: 1, requests_created: 0 }],
    [{ field_code: 'MANUFACTURER', form_label: 'Equipment Manufacturer', form_section: 'CHECKED', mark: 'VERIFIED_CORRECT' }],
    [],
  ],
};

beforeEach(() => {
  openPool.mockReset();
  oneLakeWrite.mockReset();
  oneLakeRead.mockReset();
  oneLakeDelete.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('input checks (nothing is sent)', () => {
  it('refuses an unknown location level', async () => {
    const r = await runFieldLocations({ part: 'REGION', bu: '', subAsset: '', all: 0 }, TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('refuses a position outside the globe', async () => {
    const r = await runNearestLocations({ part: 'FACILITY', latitude: 95, longitude: 0 }, TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
  });

  it('refuses a visit with a malformed id, a bad answer or a list that is not JSON', async () => {
    expect((await runSubmitFieldVisit({ ...VISIT_INPUT, submissionId: 'not-an-id' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitFieldVisit({ ...VISIT_INPUT, onSite: 'MAYBE' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitFieldVisit({ ...VISIT_INPUT, marksJson: '{"a":1}' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitFieldVisit({ ...VISIT_INPUT, latitude: 'north' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('refuses photos that are not JPEG or PNG, or not base64', async () => {
    const base = { submissionId: VISIT, photoSlot: 'WIDE_VIEW', fileName: 'a.gif', contentType: 'image/gif', dataBase64: 'AAAA', capturedAtUtc: '' };
    expect((await runUploadPhoto(base, TOKEN, getSqlToken, getStorageToken)).status).toBe('INVALID');
    expect((await runUploadPhoto({ ...base, contentType: 'image/jpeg', dataBase64: 'not base64!' }, TOKEN, getSqlToken, getStorageToken)).status).toBe('INVALID');
    expect((await runUploadPhoto({ ...base, contentType: 'image/jpeg', photoSlot: 'SELFIE' }, TOKEN, getSqlToken, getStorageToken)).status).toBe('INVALID');
    expect(oneLakeWrite).not.toHaveBeenCalled();
  });

  it('listPhotos needs exactly one of equipment and request', async () => {
    expect((await runListPhotos({ atlasEquipmentId: 0, requestId: 0 }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runListPhotos({ atlasEquipmentId: 1, requestId: 2 }, TOKEN, getSqlToken)).status).toBe('INVALID');
  });
});

describe('who is calling', () => {
  it('answers NOT_AUTHENTICATED without a token', async () => {
    const r = await runFieldForm(42, null, getSqlToken);
    expect(r.status).toBe('NOT_AUTHENTICATED');
    expect(openPool).not.toHaveBeenCalled();
  });
});

describe('reads', () => {
  it('locations: passes the part, empty parents as NULL, and reads the rows', async () => {
    const calls = makePool({ 'app.usp_field_locations': { recordset: [{ code: 'PC-1', label: 'Sub asset one', atlas_floc_id: null, heater_count: 3 }] } });
    const r = await runFieldLocations({ part: 'sub_asset', bu: 'BU-1', subAsset: '', all: 0 }, TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    expect(business(calls)[0].inputs).toMatchObject({ part: 'SUB_ASSET', bu: 'BU-1', sub_asset: null, all: 0 });
    expect(r.locations).toEqual([{ code: 'PC-1', label: 'Sub asset one', atlasFlocId: null, primaryFlocClass: null, heaterCount: 3 }]);
  });

  it('nearest: reads the distance', async () => {
    makePool({ 'app.usp_field_nearest': { recordset: [{ code: 'F1', label: 'F1', atlas_floc_id: 9, distance_miles: 1.25, bu_code: 'B', sub_asset_code: 'P' }] } });
    const r = await runNearestLocations({ part: 'WELL', latitude: 31.9, longitude: -102.1 }, TOKEN, getSqlToken);
    expect(r.locations[0]).toMatchObject({ code: 'F1', atlasFlocId: 9, distanceMiles: 1.25, buCode: 'B', subAssetCode: 'P' });
  });

  it('equipment at a location: heater flag and %', async () => {
    makePool({ 'app.usp_field_equipment': { recordset: [{ atlas_equipment_id: 42, in_heater_population: true, verification_pct: 22.22 }] } });
    const r = await runFieldEquipment({ atlasFlocId: 7, all: 1 }, TOKEN, getSqlToken);
    expect(r.equipment[0]).toMatchObject({ atlasEquipmentId: 42, inHeaterPopulation: true, verificationPct: 22.22 });
  });

  it('form: passes the caller from the token and reads both result sets', async () => {
    const calls = makePool({
      'app.usp_field_form': {
        recordsets: [
          [{ atlas_equipment_id: 42, can_submit: 1, blocked_reason: null }],
          [{ field_code: 'MANUFACTURER', form_label: 'Equipment Manufacturer', form_section: 'CHECKED', data_type: 'TEXT', max_length: 30, allows_does_not_exist: 1, list_kind: 'GOLD_MANUFACTURER', is_offered: 1 }],
        ],
      },
    });
    const r = await runFieldForm(42, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ atlas_equipment_id: 42, caller: EMAIL });
    expect(r.equipment?.canSubmit).toBe(true);
    expect(r.fields[0]).toMatchObject({ fieldCode: 'MANUFACTURER', maxLength: 30, allowsDoesNotExist: true, listKind: 'GOLD_MANUFACTURER', isOffered: true });
  });

  it('verification card: totals and fields', async () => {
    makePool({
      'app.usp_equipment_verification': {
        recordsets: [[{ key_fields_total: 9, key_fields_verified: 2, verification_pct: 22.22, visits: 1 }], [{ field_code: 'MANUFACTURER', form_label: 'M', mark: 'VERIFIED_CORRECT', is_counted: 1 }]],
      },
    });
    const r = await runEquipmentVerification(42, TOKEN, getSqlToken);
    expect(r).toMatchObject({ keyFieldsTotal: 9, keyFieldsVerified: 2, verificationPct: 22.22, visits: 1 });
    expect(r.fields[0].isCounted).toBe(true);
  });
});

describe('sending a visit', () => {
  it('passes the caller as submitted_by, upper-case words, NULL for empty texts, and reads the Summary', async () => {
    const calls = makePool({ 'app.usp_field_verification_submit': VISIT_SETS });
    const r = await runSubmitFieldVisit(VISIT_INPUT, TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    const inputs = business(calls)[0].inputs;
    expect(inputs).toMatchObject({
      submitted_by: EMAIL, submission_id: VISIT, on_site: 'YES', search_mode: 'MANUAL_FACILITY',
      well: null, latitude: null, longitude: null, device_entry_utc: null, values_json: '[]', form_version: 'FV-1',
    });
    expect(r.visit?.submissionId).toBe(VISIT);
    expect(r.rows[0]).toMatchObject({ fieldCode: 'MANUFACTURER', mark: 'VERIFIED_CORRECT' });
  });

  it('a field refused by the procedure comes back REFUSED with its number', async () => {
    makePool({ 'app.usp_field_verification_submit': refusal(50620, '"Serial": too long') });
    const r = await runSubmitFieldVisit(VISIT_INPUT, TOKEN, getSqlToken);
    expect(r.status).toBe('REFUSED');
    expect(r.errorCode).toBe(50620);
    expect(r.visit).toBeNull();
  });
});

describe('photos (D-110)', () => {
  const upload = { submissionId: VISIT, photoSlot: 'vessel_nameplate', fileName: 'plate.jpg', contentType: 'image/jpeg', dataBase64: Buffer.from('jpeg-bytes').toString('base64'), capturedAtUtc: '' };

  it('the path sits in the visit folder with the slot', () => {
    expect(photoPath(VISIT, 'WIDE_VIEW', 'image/png', new Date('2026-11-27T10:11:12.345Z'), 'abc123')).toBe(`Files/App/images/${VISIT}/WIDE_VIEW-20261127101112345-abc123.png`);
  });

  it('writes the file, then registers it with the caller and the same path', async () => {
    const calls = makePool({ 'app.usp_file_register': { recordset: [{ file_id: 5, photo_slot: 'VESSEL_NAMEPLATE', size_bytes: 10 }] } });
    oneLakeWrite.mockResolvedValue(undefined);
    const r = await runUploadPhoto(upload, TOKEN, getSqlToken, getStorageToken);
    expect(r.ok).toBe(true);
    expect(r.fileId).toBe(5);
    const written = oneLakeWrite.mock.calls[0];
    expect(written[1]).toMatch(new RegExp(`^Files/App/images/${VISIT}/VESSEL_NAMEPLATE-`));
    expect(Buffer.from(written[2] as Uint8Array).toString()).toBe('jpeg-bytes');
    expect(business(calls)[0].inputs).toMatchObject({ uploaded_by: EMAIL, file_path: written[1], size_bytes: 10, photo_slot: 'VESSEL_NAMEPLATE' });
    expect(oneLakeDelete).not.toHaveBeenCalled();
  });

  it('a refused registration deletes the file it just wrote', async () => {
    makePool({ 'app.usp_file_register': refusal(50702, 'another person') });
    oneLakeWrite.mockResolvedValue(undefined);
    const r = await runUploadPhoto(upload, TOKEN, getSqlToken, getStorageToken);
    expect(r.status).toBe('REFUSED');
    expect(oneLakeDelete).toHaveBeenCalledWith(getStorageToken, oneLakeWrite.mock.calls[0][1]);
  });

  it('a failed write registers nothing', async () => {
    const calls = makePool({ 'app.usp_file_register': { recordset: [] } });
    oneLakeWrite.mockRejectedValue(new Error('Storage access was refused (403)'));
    const r = await runUploadPhoto(upload, TOKEN, getSqlToken, getStorageToken);
    expect(r.status).toBe('FAILED');
    expect(business(calls)).toHaveLength(0);
    expect(oneLakeDelete).not.toHaveBeenCalled();
  });

  it('getPhoto reads the stored path and returns base64', async () => {
    makePool({ 'app.usp_file_get': { recordset: [{ file_id: 5, file_path: `Files/App/images/${VISIT}/x.jpg`, file_name: 'x.jpg', content_type: 'image/jpeg' }] } });
    oneLakeRead.mockResolvedValue(new Uint8Array(Buffer.from('pixels')));
    const r = await runGetPhoto(5, TOKEN, getSqlToken, getStorageToken);
    expect(oneLakeRead).toHaveBeenCalledWith(getStorageToken, `Files/App/images/${VISIT}/x.jpg`);
    expect(r).toMatchObject({ ok: true, fileId: 5, contentType: 'image/jpeg', dataBase64: Buffer.from('pixels').toString('base64') });
  });
});
