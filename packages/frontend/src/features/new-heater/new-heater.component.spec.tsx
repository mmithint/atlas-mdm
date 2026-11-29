import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const fns = vi.hoisted(() => ({
  getFieldLocations: vi.fn(),
  getNewRecordForm: vi.fn(),
  findNewRecordCandidates: vi.fn(),
  searchParentFloc: vi.fn(),
  submitNewRecord: vi.fn(),
  getNewRecord: vi.fn(),
}));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { NewHeaterPage } from './new-heater.component';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };
const loc = (code: string, atlasFlocId: number | null = null) => ({ code, label: code, atlasFlocId, primaryFlocClass: null, heaterCount: 1 });
const FORM = { ...OK, parent: null, fields: [], lists: [] };

beforeEach(() => {
  Object.values(fns).forEach((f) => f.mockReset());
  fns.getFieldLocations.mockImplementation(async ({ part }: { part: string }) => ({
    ...OK,
    locations: part === 'BU' ? [loc('BU-1')] : part === 'SUB_ASSET' ? [loc('PC-1')] : [loc('FAC-1', 7)],
  }));
  fns.getNewRecordForm.mockResolvedValue(FORM);
  fns.findNewRecordCandidates.mockResolvedValue({ ...OK, candidates: [] });
});

describe('New heater page (desktop)', () => {
  it('finds the parent by search', async () => {
    fns.searchParentFloc.mockResolvedValue({ ...OK, flocs: [{ atlasFlocId: 7, functionalLocation: 'SYN-FLOC', description: 'Synthetic', primaryFlocClass: null, profitCenterName: null, equipmentCount: 2 }] });
    render(<NewHeaterPage resendText={null} />);
    fireEvent.change(screen.getByLabelText('FLOC code or description'), { target: { value: 'syn' } });
    fireEvent.click(screen.getByRole('button', { name: 'Search' }));
    fireEvent.click(await screen.findByRole('button', { name: /SYN-FLOC/ }));
    await waitFor(() => expect(fns.getNewRecordForm).toHaveBeenCalledWith({ parentAtlasFlocId: 7, equipClass: '' }));
    expect(screen.getByRole('button', { name: 'Change' })).toBeTruthy();
  });

  it('finds the parent by the cascade (NEW-01)', async () => {
    render(<NewHeaterPage resendText={null} />);
    fireEvent.click(screen.getByRole('button', { name: 'Browse by location' }));
    fireEvent.click(screen.getByRole('button', { name: 'Manual - Facility' }));
    fireEvent.change(await screen.findByLabelText('Select Business Unit'), { target: { value: 'BU-1' } });
    fireEvent.change(await screen.findByLabelText('Select Sub Asset'), { target: { value: 'PC-1' } });
    fireEvent.change(await screen.findByLabelText('Select Facility'), { target: { value: 'FAC-1' } });
    await waitFor(() => expect(fns.getNewRecordForm).toHaveBeenCalledWith({ parentAtlasFlocId: 7, equipClass: '' }));
    expect(screen.getByRole('button', { name: 'Change' })).toBeTruthy();
  });
});
