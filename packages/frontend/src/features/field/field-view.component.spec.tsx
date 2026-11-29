import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const fns = vi.hoisted(() => ({
  getFieldLocations: vi.fn(),
  getNearestLocations: vi.fn(),
  getFieldEquipment: vi.fn(),
  getFieldForm: vi.fn(),
  getFieldFormLists: vi.fn(),
  submitFieldVisit: vi.fn(),
  uploadPhoto: vi.fn(),
  getNewRecordForm: vi.fn(),
  findNewRecordCandidates: vi.fn(),
  submitNewRecord: vi.fn(),
  searchParentFloc: vi.fn(),
}));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { FieldView } from './field-view.component';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };
const REFUSED = (errorCode: number, error: string) => ({ ...OK, ok: false, status: 'REFUSED', error, errorCode });
const loc = (code: string, atlasFlocId: number | null = null) => ({ code, label: code, atlasFlocId, primaryFlocClass: null, heaterCount: 1 });

const FIELD = {
  entityType: 'EQUIPMENT',
  dataType: 'TEXT',
  unit: null,
  allowsDoesNotExist: false,
  listKind: 'NONE',
  currentLabel: null,
  isOffered: true,
  openRequestRef: null,
};
const FORM = {
  ...OK,
  equipment: {
    atlasEquipmentId: 42,
    equipmentNumber: '10000042',
    equipmentTagNumber: 'TF-TAG-1',
    equipmentDescription: 'TEST HEATER',
    functionalLocation: 'TEST-FLOC',
    atlasFlocId: 7,
    primaryEquipClass: 'HEATER',
    primaryFlocClass: 'FAC_BAT',
    inHeaterPopulation: true,
    verificationPct: 0,
    canSubmit: true,
    blockedReason: null,
  },
  fields: [
    { ...FIELD, fieldCode: 'SERIAL_NUMBER', formLabel: 'Equipment Serial Number', formSection: 'CHECKED', maxLength: 30, currentValue: 'SN-1', displayOrder: 7 },
    { ...FIELD, fieldCode: 'BURNER_COUNT', formLabel: 'Burner Count (Internals)', formSection: 'ATTRIBUTE', dataType: 'INTEGER', maxLength: 5, currentValue: null, displayOrder: 21 },
  ],
};
const VISIT = {
  ...OK,
  visit: {
    submissionId: 'x', atlasEquipmentId: 42, equipmentNumber: '10000042', equipmentTagNumber: 'TF-TAG-1', equipmentDescription: 'TEST HEATER',
    onSite: 'YES', searchMode: 'MANUAL_FACILITY', finalParentLocation: 'FAC-1', businessUnit: 'BU-1', subAsset: 'PC-1', facility: 'FAC-1', well: null,
    submittedBy: 'tf@example.test', submittedAtUtc: '2026-11-27T10:00:00.000Z', markedVerified: 0, markedCorrection: 1, markedNotVerified: 0,
    valuesEntered: 0, requestsCreated: 1, requestsLinked: 0,
  },
  rows: [
    { fieldCode: 'SERIAL_NUMBER', formLabel: 'Equipment Serial Number', formSection: 'CHECKED', mark: 'CORRECTION_REQUIRED', valueShown: 'SN-1', observedValue: 'SN-2', requestId: 900, requestRef: 'CR-000900', requestOutcome: 'CREATED', requestStatus: 'PENDING_RESPONSIBLE' },
  ],
  photos: [],
};

beforeEach(() => {
  Object.values(fns).forEach((f) => f.mockReset());
  fns.getFieldLocations.mockImplementation(async ({ part }: { part: string }) => ({
    ...OK,
    locations: part === 'BU' ? [loc('BU-1')] : part === 'SUB_ASSET' ? [loc('PC-1')] : [loc('FAC-1', 7)],
  }));
  fns.getFieldEquipment.mockResolvedValue({
    ...OK,
    equipment: [{ atlasEquipmentId: 42, equipmentNumber: '10000042', equipmentTagNumber: 'TF-TAG-1', equipmentDescription: 'TEST HEATER', primaryEquipClass: 'HEATER', manufacturer: null, functionalLocation: 'TEST-FLOC', atlasFlocId: 7, inHeaterPopulation: true, verificationPct: 0 }],
  });
  fns.getFieldForm.mockResolvedValue(FORM);
  fns.getFieldFormLists.mockResolvedValue({ ...OK, values: [] });
  fns.submitFieldVisit.mockResolvedValue(VISIT);
});

const NF = { dataType: 'TEXT', decimals: null, unit: null, listKind: 'NONE', domainName: null, parentFieldCode: null, isRequiredSubmit: false, isRequiredFinal: false, prefillSource: null, prefillValue: null, requiredSource: 'FALLBACK' };
const NEW_FORM = {
  ...OK,
  parent: { atlasFlocId: 7, functionalLocation: 'FAC-1', description: null, profitCenterName: 'PC-1', primaryFlocClass: null, inSap: true },
  fields: [
    { ...NF, fieldCode: 'EQUIP_CLASS', section: 'IDENTITY', label: 'Equipment class', listKind: 'CLASS', maxLength: 20, isRequiredSubmit: true, displayOrder: 1 },
    { ...NF, fieldCode: 'EQUIPMENT_DESCRIPTION', section: 'IDENTITY', label: 'Description', maxLength: 40, isRequiredSubmit: true, displayOrder: 2 },
    { ...NF, fieldCode: 'PID_TAG', section: 'IDENTITY', label: 'P&ID tag', maxLength: 60, displayOrder: 3 },
    { ...NF, fieldCode: 'EQUIPMENT_TAG_NUMBER', section: 'IDENTITY', label: 'Tech ID', maxLength: 25, displayOrder: 4 },
    { ...NF, fieldCode: 'H:equipment.startup_date', section: 'SAP', label: 'Start-up date', dataType: 'DATE', maxLength: null, isRequiredFinal: true, displayOrder: 304 },
  ],
  lists: [{ listKind: 'CLASS', domainName: null, parentCode: '', code: 'SYN_CLASS', label: 'Synthetic class' }],
};

async function pickLocationAndHeater(presence = 'Equipment found in search below & equipment exists on site') {
  render(<FieldView />);
  fireEvent.click(screen.getByRole('button', { name: 'Manual - Facility' }));
  fireEvent.change(await screen.findByLabelText('Select Business Unit'), { target: { value: 'BU-1' } });
  fireEvent.change(await screen.findByLabelText('Select Sub Asset'), { target: { value: 'PC-1' } });
  fireEvent.change(await screen.findByLabelText('Select Facility'), { target: { value: 'FAC-1' } });
  fireEvent.click(await screen.findByLabelText(presence));
}

describe('Field view', () => {
  it('walks the cascade, fills the Final Parent Location and lists the heater under it', async () => {
    await pickLocationAndHeater();
    expect(fns.getFieldLocations).toHaveBeenCalledWith({ part: 'SUB_ASSET', bu: 'BU-1', subAsset: '', all: 0 });
    expect(fns.getFieldLocations).toHaveBeenCalledWith({ part: 'FACILITY', bu: 'BU-1', subAsset: 'PC-1', all: 0 });
    expect(await screen.findByLabelText('Select Existing Equipment')).toBeTruthy();
    expect(fns.getFieldEquipment).toHaveBeenCalledWith({ atlasFlocId: 7, all: 0 });
    expect(screen.getByText('FAC-1')).toBeTruthy(); // the locked Final Parent Location
  });

  it('a correction needs a value before Next; then Send creates the request and shows the Summary', async () => {
    await pickLocationAndHeater();
    fireEvent.change(await screen.findByLabelText('Select Existing Equipment'), { target: { value: '42' } });
    const group = await screen.findByRole('radiogroup', { name: 'Equipment Serial Number' });
    expect(within(group).getByRole('radio', { name: 'Did Not Verify' }).getAttribute('aria-checked')).toBe('true');
    fireEvent.click(within(group).getByRole('radio', { name: 'Correction Required' }));
    const next = screen.getByRole('button', { name: 'Next' }) as HTMLButtonElement;
    expect(next.disabled).toBe(true);
    expect(screen.getByText('Enter the correct value.')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('What is the correct Serial Number?'), { target: { value: 'SN-2' } });
    expect(next.disabled).toBe(false);
    fireEvent.click(next);
    fireEvent.click(await screen.findByRole('button', { name: 'Send' }));
    expect(await screen.findByText('Visit sent')).toBeTruthy();
    const sent = fns.submitFieldVisit.mock.calls[0]![0] as Record<string, unknown>;
    expect(sent).toMatchObject({ atlasEquipmentId: 42, onSite: 'YES', searchMode: 'MANUAL_FACILITY', businessUnit: 'BU-1', subAsset: 'PC-1', facility: 'FAC-1', well: '', finalParentAtlasFlocId: 7 });
    expect(JSON.parse(sent['marksJson'] as string)).toEqual([{ field_code: 'SERIAL_NUMBER', mark: 'CORRECTION_REQUIRED', value_shown: 'SN-1', new_value: 'SN-2' }]);
    expect(JSON.parse(sent['valuesJson'] as string)).toEqual([]);
    expect(screen.getByRole('link', { name: 'CR-000900' }).getAttribute('href')).toBe('#/requests/900');
  });

  it('a refusal from the server stays on the page with its sentence', async () => {
    fns.submitFieldVisit.mockResolvedValue(REFUSED(50620, '"Equipment Serial Number": the value is longer than 30 characters'));
    await pickLocationAndHeater();
    fireEvent.change(await screen.findByLabelText('Select Existing Equipment'), { target: { value: '42' } });
    await screen.findByRole('radiogroup', { name: 'Equipment Serial Number' });
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    fireEvent.click(await screen.findByRole('button', { name: 'Send' }));
    expect(await screen.findByText(/longer than 30 characters/)).toBeTruthy();
    expect(screen.queryByText('Visit sent')).toBeNull();
  });

  it('"does not exist on site" sends the visit with no checks', async () => {
    await pickLocationAndHeater('Equipment found in search below but does not exist on site');
    fireEvent.change(await screen.findByLabelText('Select Existing Equipment'), { target: { value: '42' } });
    expect(await screen.findByText(/No checks, values or requests are sent/)).toBeTruthy();
    expect(screen.queryByRole('radiogroup')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    fireEvent.click(await screen.findByRole('button', { name: 'Send' }));
    await waitFor(() => expect(fns.submitFieldVisit).toHaveBeenCalled());
    expect(fns.submitFieldVisit.mock.calls[0]![0]).toMatchObject({ onSite: 'NO', marksJson: '[]', valuesJson: '[]' });
  });

  it('"not found in search" opens the new heater form with the location locked (APP-7b) and lists no equipment', async () => {
    fns.getNewRecordForm.mockResolvedValue(NEW_FORM);
    await pickLocationAndHeater('Equipment not found in search below, but exists on site');
    expect(await screen.findByRole('region', { name: 'The heater' })).toBeTruthy();
    expect(fns.getNewRecordForm).toHaveBeenCalledWith({ parentAtlasFlocId: 7, equipClass: '' });
    expect(screen.queryByLabelText('FLOC code or description')).toBeNull(); // no picker: the parent is the visit's location
    expect(fns.getFieldEquipment).not.toHaveBeenCalled();
  });

  it('a new heater from the field is sent with the visit facts, then shows the request', async () => {
    fns.getNewRecordForm.mockResolvedValue(NEW_FORM);
    fns.findNewRecordCandidates.mockResolvedValue({ ...OK, candidates: [] });
    fns.submitNewRecord.mockResolvedValue({ ...OK, requestId: 9, requestRef: 'CR-000009', outcome: 'CREATED', responsibleGroup: 'G1', accountableGroup: 'G2' });
    await pickLocationAndHeater('Equipment not found in search below, but exists on site');
    fireEvent.change(await screen.findByLabelText(/Equipment class/), { target: { value: 'SYN_CLASS' } });
    // the form reads its pre-fill again for the chosen class
    fireEvent.change(await screen.findByLabelText(/^Description/), { target: { value: 'SYN heater' } });
    fireEvent.change(await screen.findByLabelText(/^Tech ID/), { target: { value: 'SYN-1' } });
    const next = screen.getByRole('button', { name: 'Next' });
    await waitFor(() => expect((next as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(next);
    fireEvent.click(await screen.findByRole('button', { name: 'Send request' }));
    await waitFor(() => expect(fns.submitNewRecord).toHaveBeenCalled());
    const sent = fns.submitNewRecord.mock.calls[0]![0] as Record<string, unknown>;
    expect(sent).toMatchObject({ parentAtlasFlocId: 7, searchMode: 'MANUAL_FACILITY', businessUnit: 'BU-1', subAsset: 'PC-1', facility: 'FAC-1', requestId: 0 });
    expect(JSON.parse(sent['valuesJson'] as string)).toEqual(
      expect.arrayContaining([{ field_code: 'EQUIP_CLASS', value: 'SYN_CLASS' }, { field_code: 'EQUIPMENT_TAG_NUMBER', value: 'SYN-1' }])
    );
    expect(await screen.findByText('CR-000009')).toBeTruthy();
  });

  it('a person who may not submit sees why, and cannot go on', async () => {
    fns.getFieldForm.mockResolvedValue({ ...FORM, equipment: { ...FORM.equipment, canSubmit: false, blockedReason: 'You are not registered yet: ask for access first.' } });
    await pickLocationAndHeater();
    fireEvent.change(await screen.findByLabelText('Select Existing Equipment'), { target: { value: '42' } });
    expect(await screen.findByText('You are not registered yet: ask for access first.')).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Next' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('the nearest modes explain when the device gives no location (B19), with the map views not available', async () => {
    render(<FieldView />);
    fireEvent.click(screen.getByRole('button', { name: 'Geolocation - Facility' }));
    expect(await screen.findByText(/This device gives no location/)).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Satellite' }) as HTMLButtonElement).disabled).toBe(true);
    expect(fns.getNearestLocations).not.toHaveBeenCalled();
  });
});
